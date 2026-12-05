{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE FlexibleContexts  #-}
{-# LANGUAGE TemplateHaskell   #-}

-- | Daily sync CLI.
--
-- Runs an incremental sync with a 7-day backfill and exits 1 when any metric
-- errored, then backs up the database (see Backup), also exiting 1 when that
-- fails. Shares the settings/.env loading with the web app but builds only a
-- DB pool (no full foundation). Logs go wherever LOG_FILE points, defaulting to
-- stdout; see Logging.
module DailySync (dailySyncMain) where

import ClassyPrelude
import Control.Monad.Logger        (LoggingT, logError, logInfo)
import Database.Persist.Sqlite     (createSqlitePool, runSqlPool, runMigrationSilent, sqlDatabase, sqlPoolSize)
import qualified Data.Map.Strict  as M
import System.Exit                (exitWith, ExitCode (..))
import System.Log.FastLogger      (flushLogStr)

import Application (getAppSettings)
import Backup      (backupDatabase)
import DateText    (todayIn)
import Logging     (AppLog, newAppLog, newAppLoggerSet, runLog)
import Settings    (AppSettings, appBackupDir, appBackupKeep, appDatabaseConf,
                    appLogFile, appOuraToken, appShouldLogAll, appTimeZone)
import Model       (migrateAll)
import Oura        (realClient)
import Sync        (fileHeartrateInZone, runSync, SyncResult (..))

backfillDays :: Int
backfillDays = 7

dailySyncMain :: IO ()
dailySyncMain = do
    settings <- getAppSettings
    loggerSet' <- newAppLoggerSet (appLogFile settings)
    -- The Oura client logs from plain IO through this same set.
    appLog <- newAppLog loggerSet'
    code <- runLog (appShouldLogAll settings) loggerSet' (dailySync settings appLog)
    flushLogStr loggerSet'
    exitWith code

dailySync :: AppSettings -> AppLog -> LoggingT IO ExitCode
dailySync settings appLog = do
    let token = appOuraToken settings
    if null token
        then do
            $logError "OURA_TOKEN not set"
            return (ExitFailure 1)
        else do
            $logInfo $ "starting daily sync (backfill_days="
                     <> tshow backfillDays <> ")"
            let zone = appTimeZone settings
            today <- todayIn zone
            let client = realClient appLog zone token
            pool <- createSqlitePool
                (sqlDatabase (appDatabaseConf settings))
                (sqlPoolSize (appDatabaseConf settings))
            -- Apply migrations first, which adds the sync_log.last_synced_at
            -- column if missing, and file the heart rate in the zone's days.
            _ <- runSqlPool (runMigrationSilent migrateAll) pool
            runSqlPool (fileHeartrateInZone zone) pool
            result <- flip runSqlPool pool $
                runSync zone today client Nothing Nothing Nothing backfillDays

            -- Individual failures are already logged by Sync.tryOura.
            $logInfo "daily sync done"
            -- Back up even after a failed sync: the point is the advice
            -- history, which the sync does not touch.
            backedUp <- forM (appBackupDir settings) $ \dir -> do
                r <- tryAny $ backupDatabase pool dir
                                (appBackupKeep settings) today
                case r of
                    Left e   -> False <$ $logError ("backup failed: " <> tshow e)
                    Right () -> return True
            return $ if M.null (syncErrors result) && fromMaybe True backedUp
                     then ExitSuccess
                     else ExitFailure 1
