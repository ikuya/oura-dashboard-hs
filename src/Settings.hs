{-# LANGUAGE CPP               #-}
{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE RecordWildCards   #-}
{-# LANGUAGE TemplateHaskell   #-}
-- | Settings are centralized, as much as possible, into this file. This
-- includes database connection settings, static file locations, etc.
-- In addition, you can configure a number of different aspects of Yesod
-- by overriding methods in the Yesod typeclass. That instance is
-- declared in the Foundation.hs file.
module Settings where

import ClassyPrelude.Yesod
import qualified Control.Exception as Exception
import qualified Control.Monad.Fail as Fail
import Data.Aeson                  (Result (..), fromJSON, withObject, (.!=),
                                    (.:?))
import Data.FileEmbed              (embedFile)
import Data.Yaml                   (decodeEither')
import Database.Persist.Sqlite     (SqliteConf)
import Language.Haskell.TH.Syntax  (Exp, Name, Q)
import DateText                     (Zone, parseZone)
import Language                     (Language (..))
import Network.Wai.Handler.Warp    (HostPreference)
import Yesod.Default.Config2       (applyEnvValue, configSettingsYml)
import Yesod.Default.Util          (WidgetFileSettings, widgetFileNoReload,
                                    widgetFileReload)

-- | Runtime settings to configure this application. These settings can be
-- loaded from various sources: defaults, environment variables, config files,
-- theoretically even a database.
data AppSettings = AppSettings
    { appStaticDir              :: String
    -- ^ Directory from which to serve static files.
    , appDatabaseConf           :: SqliteConf
    -- ^ Configuration settings for accessing the database.
    , appRoot                   :: Maybe Text
    -- ^ Base for all generated URLs. If @Nothing@, determined
    -- from the request headers.
    , appHost                   :: HostPreference
    -- ^ Host/interface the server should bind to.
    , appPort                   :: Int
    -- ^ Port to listen on
    , appIpFromHeader           :: Bool
    -- ^ Get the IP address from the header when logging. Useful when sitting
    -- behind a reverse proxy.

    , appDetailedRequestLogging :: Bool
    -- ^ Use detailed request logging system
    , appShouldLogAll           :: Bool
    -- ^ Should all log messages be displayed?
    , appReloadTemplates        :: Bool
    -- ^ Use the reload version of templates
    , appSkipCombining          :: Bool
    -- ^ Perform no stylesheet/script combining

    -- Example app-specific configuration values.
    , appCopyright              :: Text
    -- ^ Copyright text to appear in the footer of the page
    , appAnalytics              :: Maybe Text
    -- ^ Google Analytics code

    , appAuthDummyLogin         :: Bool
    -- ^ Indicate if auth dummy login should be enabled.

    -- App secrets, sourced from .env via environment variables.
    , appOuraToken              :: Text
    -- ^ Oura Ring personal access token. Empty if unset.
    , appSecretKey              :: Text
    -- ^ Session signing key. Required; validated in makeFoundation.
    , appPassword               :: Text
    -- ^ bcrypt hash of the dashboard password. Empty if unset.
    , appSecureCookies          :: Bool
    -- ^ Mark the session cookie Secure and send HSTS. Only for HTTPS: over
    -- plain HTTP the browser would never send the cookie back.

    , appLogFile                :: Maybe FilePath
    -- ^ Log destination. @Nothing@ (the default) logs to stdout; a path logs
    -- there instead. Rotation is left to logrotate.
    , appAccessLogFile          :: Maybe FilePath
    -- ^ Request-log destination. @Nothing@ (the default) merges request lines
    -- into 'appLogFile', preserving the previous single-file behavior.

    , appBackupDir              :: Maybe FilePath
    -- ^ Where the daily sync writes its database backups. @Nothing@ (the
    -- default) turns backups off.
    , appBackupKeep             :: Int
    -- ^ How many daily backups to keep; older ones are deleted.

    , appAdviceLang             :: Language
    -- ^ The language advice is written in when the request does not name
    -- one: always for the scheduled CLI, and for a web request without a
    -- valid @lang@.

    , appTimeZone               :: Zone
    -- ^ The zone the app's days are counted in (see 'DateText.Zone').
    }

instance FromJSON AppSettings where
    parseJSON = withObject "AppSettings" $ \o -> do
        let defaultDev =
#ifdef DEVELOPMENT
                True
#else
                False
#endif
        appStaticDir              <- o .: "static-dir"
        appDatabaseConf           <- o .: "database"
        appRoot                   <- o .:? "approot"
        appHost                   <- fromString <$> o .: "host"
        appPort                   <- o .: "port"
        appIpFromHeader           <- o .: "ip-from-header"

        dev                       <- o .:? "development"      .!= defaultDev

        appDetailedRequestLogging <- o .:? "detailed-logging" .!= dev
        appShouldLogAll           <- o .:? "should-log-all"   .!= dev
        appReloadTemplates        <- o .:? "reload-templates" .!= dev
        appSkipCombining          <- o .:? "skip-combining"   .!= dev

        appCopyright              <- o .:  "copyright"
        appAnalytics              <- o .:? "analytics"

        appAuthDummyLogin         <- o .:? "auth-dummy-login"      .!= dev

        appOuraToken              <- o .:? "oura-token"   .!= ""
        appSecretKey              <- o .:? "secret-key"   .!= ""
        appPassword               <- o .:? "app-password" .!= ""
        appSecureCookies          <- o .:? "secure-cookies" .!= False

        -- An unset LOG_FILE arrives as "", which means stdout.
        logFile                   <- o .:? "log-file"     .!= ""
        let appLogFile = if null logFile then Nothing else Just logFile

        -- Likewise, an unset ACCESS_LOG_FILE means "merge into appLogFile".
        accessLogFile             <- o .:? "access-log-file" .!= ""
        let appAccessLogFile =
                if null accessLogFile then Nothing else Just accessLogFile

        -- An unset BACKUP_DIR means no backups (dev runs against a copy).
        backupDir                 <- o .:? "backup-dir"   .!= ""
        let appBackupDir = if null backupDir then Nothing else Just backupDir
        appBackupKeep             <- o .:? "backup-keep"  .!= 14

        appAdviceLang             <- o .:? "advice-language" .!= Ja

        timeZoneName              <- o .:? "time-zone" .!= "Asia/Tokyo"
        appTimeZone               <- maybe
            (Fail.fail ("unknown time-zone: " <> unpack timeZoneName))
            return (parseZone timeZoneName)

        return AppSettings {..}

-- | Settings for 'widgetFile', such as which template languages to support and
-- default Hamlet settings.
--
-- For more information on modifying behavior, see:
--
-- https://github.com/yesodweb/yesod/wiki/Overriding-widgetFile
widgetFileSettings :: WidgetFileSettings
widgetFileSettings = def

-- | How static files should be combined.
combineSettings :: CombineSettings
combineSettings = def

-- The rest of this file contains settings which rarely need changing by a
-- user.

widgetFile :: String -> Q Exp
widgetFile = (if appReloadTemplates compileTimeAppSettings
                then widgetFileReload
                else widgetFileNoReload)
              widgetFileSettings

-- | Raw bytes at compile time of @config/settings.yml@
configSettingsYmlBS :: ByteString
configSettingsYmlBS = $(embedFile configSettingsYml)

-- | @config/settings.yml@, parsed to a @Value@.
configSettingsYmlValue :: Value
configSettingsYmlValue = either Exception.throw id
                       $ decodeEither' configSettingsYmlBS

-- | A version of @AppSettings@ parsed at compile time from @config/settings.yml@.
compileTimeAppSettings :: AppSettings
compileTimeAppSettings =
    case fromJSON $ applyEnvValue False mempty configSettingsYmlValue of
        Error e -> error e
        Success settings -> settings

-- The following two functions can be used to combine multiple CSS or JS files
-- at compile time to decrease the number of http requests.
-- Sample usage (inside a Widget):
--
-- > $(combineStylesheets 'StaticR [style1_css, style2_css])

combineStylesheets :: Name -> [Route Static] -> Q Exp
combineStylesheets = combineStylesheets'
    (appSkipCombining compileTimeAppSettings)
    combineSettings

combineScripts :: Name -> [Route Static] -> Q Exp
combineScripts = combineScripts'
    (appSkipCombining compileTimeAppSettings)
    combineSettings
