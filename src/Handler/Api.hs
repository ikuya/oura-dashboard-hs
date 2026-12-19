{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TemplateHaskell   #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE TypeFamilies      #-}

-- | JSON API handlers (metrics, heartrate, sync).
-- Advice handlers live in Handler.Advice.
module Handler.Api where

import Import
import qualified Data.Aeson as A
import qualified Data.Aeson.Key as K
import qualified Data.Aeson.KeyMap as KM
import qualified Data.Map.Strict as M
import qualified Data.Text as T
import Network.HTTP.Types (status202, status400, status500)

import DateText (DateRange (..), DayText, addDaysT, parseDayText, todayIn)
import Handler.Common (jsonBodyOrEmpty)
import Json (jsonArray, jsonText, jsonLookup)
import Metric (Metric (..), allDailyMetrics, dailyMetricName,
               metricName, parseDailyMetric, seriesMetrics)
import qualified Db
import qualified Workout
import KeyedCache (cachedFor)
import qualified Sync
import Oura (realClient)

-- | Parse start/end query params, defaulting end=today, start=30 days ago.
parseRange :: Handler DateRange
parseRange = do
    today <- todayIn =<< getsYesod (appTimeZone . appSettings)
    end   <- paramOr "end" today
    start <- paramOr "start" (addDaysT (-30) today)
    return (DateRange start end)
  where
    paramOr name fallback =
        maybe (return fallback) (requireDayText name) =<< lookupGetParam name

-- | A @YYYY-MM-DD@ value supplied by the client, or a 400.
--
-- Wrapping the raw text in 'DayText' unchecked is not enough: such a day goes
-- on to calendar arithmetic (the heartrate windows in @Sync@ walk backwards
-- with 'addDaysT'), where @DateText.parseDay@ answers an impossible date like
-- @1999-13-45@ with @error@ — a 500 for what is really a bad request.
requireDayText :: Text -> Text -> Handler DayText
requireDayText name raw =
    maybe (sendStatusJSON status400
              (A.object ["error" A..= ("Invalid " <> name <> " date: " <> raw)]))
          return
          (parseDayText raw)

-- Metrics ----------------------------------------------------------------

getMetricsR :: Handler Value
getMetricsR = do
    range <- parseRange
    requested <- lookupGetParam "metric"
    let names = maybe [] commaList requested
        metrics = case requested of
            Nothing -> allDailyMetrics
            Just _  -> mapMaybe parseDailyMetric names
    byMetric <- runDB $ M.fromList <$>
        forM metrics (\m ->
            (,) (dailyMetricName m) <$> Db.getDailyMetrics m range)
    returnJson byMetric

getMetricR :: Text -> Handler Value
getMetricR name = do
    metric <- maybe (sendStatusJSON status400
                        (A.object ["error" A..= ("Unknown metric: " <> name)]))
                    return
                    (parseDailyMetric name)
    range <- parseRange
    fields <- lookupGetParam "fields"
    rows <- runDB $ Db.getDailyMetrics metric range
    returnJson (maybe rows (\f -> map (onlyFields (commaList f)) rows) fields)

-- | The non-empty, trimmed items of a comma-separated query value.
commaList :: Text -> [Text]
commaList = filter (not . null) . map T.strip . T.splitOn ","

-- | Keep @day@ and @score@ plus the named fields of a metric row. A row
-- carries bulky series (the activity row holds per-minute data), so a client
-- that wants a few fields over the whole history asks for just those.
onlyFields :: [Text] -> A.Value -> A.Value
onlyFields names (A.Object o) = A.Object (KM.filterWithKey (\k _ -> k `elem` keep) o)
  where keep = "day" : "score" : map K.fromText names
onlyFields _ v = v

-- | The monthly means over every stored day, for the long-term view. Unlike
-- the other reads it takes no range: its point is the whole history. That
-- makes it the slowest read, so the result is reused until a sync (from here
-- or from cron) changes the sync_log stamps. Stamps and means are read in one
-- transaction, so a cached value always matches the key it is stored under.
getMonthlyR :: Handler Value
getMonthlyR = do
    cache <- getsYesod appMonthlyCache
    returnJson =<< runDB (do
        stamps <- Db.getSyncStamps
        cachedFor cache stamps Db.getMonthlyMeans)

-- Heartrate --------------------------------------------------------------

getHeartrateR :: Handler Value
getHeartrateR = do
    range <- parseRange
    rows <- runDB $ Db.getHeartrate range
    returnJson rows

-- Sleep periods ----------------------------------------------------------

-- | Sleep period documents in the range, narrowed to the fields the sleep
-- stage charts read. Several records can share a @day@, so unlike the daily
-- metrics this is a flat array rather than a map.
getSleepPeriodsR :: Handler Value
getSleepPeriodsR = do
    range <- parseRange
    rows <- runDB $ Db.getSleepPeriods range
    returnJson rows

-- Events -----------------------------------------------------------------

-- | The tags, workouts and sessions touching the range, keyed by kind
-- (@tags@, @workouts@, @sessions@), each in the order they started.
getEventsR :: Handler Value
getEventsR = do
    range <- parseRange
    events <- runDB $ Db.getAllEvents range
    returnJson events

-- | The mean heart rate of each workout in the range.
getWorkoutHeartrateR :: Handler Value
getWorkoutHeartrateR = do
    range <- parseRange
    rows <- runDB $ Workout.getWorkoutHeartrate range
    returnJson rows

-- Sync -------------------------------------------------------------------

getSyncStatusR :: Handler Value
getSyncStatusR = do
    status <- runDB Db.getSyncStatus
    returnJson status

postSyncR :: Handler Value
postSyncR = do
    body <- jsonBodyOrEmpty
    let field k = jsonText =<< jsonLookup k body
        requestedMetrics = mapMaybe parseMetricName
                               <$> (jsonArray =<< jsonLookup "metrics" body)
    requestedStart <- traverse (requireDayText "start") (field "start")
    mrequestedEnd  <- traverse (requireDayText "end") (field "end")
    app <- getYesod
    let zone = appTimeZone (appSettings app)
    today <- todayIn zone
    let requestedEnd = fromMaybe today mrequestedEnd

    client <- case appOuraClientOverride app of
        Just c  -> return c
        Nothing -> do
            let token = appOuraToken (appSettings app)
            when (null token) $
                sendStatusJSON status500 (A.object ["error" A..= ("OURA_TOKEN not set" :: Text)])
            return (realClient (appPlainLogger app) zone token)
    result <- runDB $ Sync.runSync zone today client requestedStart (Just requestedEnd) requestedMetrics 0
    sendStatusJSON status202 (syncResultToJson result)

-- | Convert SyncResult to the {"synced": {...}, "errors": {...}} response shape.
syncResultToJson :: Sync.SyncResult -> Value
syncResultToJson r = A.object
    [ "synced" A..= M.mapKeys metricName (Sync.syncedCounts r)
    , "errors" A..= M.mapKeys metricName (Sync.syncErrors r)
    ]

-- | A metric name from the request body. The series are sync targets but not
-- daily metrics, so they are matched by name before falling back.
parseMetricName :: Value -> Maybe Metric
parseMetricName v = do
    name <- jsonText v
    let series = [ (metricName m, m) | m <- seriesMetrics ]
    lookup name series <|> (Daily <$> parseDailyMetric name)
