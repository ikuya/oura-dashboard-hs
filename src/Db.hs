{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE FlexibleContexts  #-}

-- | Database layer.
--
-- Query functions that merge the opaque @data_json@ blob with the @day@/@score@
-- columns return aeson 'Value's, so the JSON API passes the stored documents
-- through unchanged. Raw SQL is used where a query relies on
-- @INSERT OR REPLACE@, @INSERT OR IGNORE@, @substr()@, @date()@ or @GROUP BY@.
module Db
    ( nowIso
      -- * Daily metrics
    , upsertDailyMetric
    , getDailyMetrics
    , getDailyMetricsBulk
    , groupInOrder
      -- * Heart rate
    , upsertHeartrateBatch
    , retagHeartrateDays
    , getHeartrate
      -- * Sleep periods
    , upsertSleepPeriods
    , getSleepPeriods
    , mainSleepPeriod
    , periodSeconds
      -- * Tags, workouts and sessions
    , replaceEvents
    , getEvents
    , getAllEvents
      -- * Long-term series
    , getMonthlyMeans
    , getLongTermSeries
    , getScoreAverages
      -- * Advice
    , SavedAdvice (..)
    , saveAdvice
    , getAdviceDates
    , getAdviceBefore
    , getAdviceAt
    , getAdviceForDate
    , Followup (..)
    , saveFollowup
    , getFollowups
      -- * Sync log
    , updateSyncLog
    , getLastSyncedDay
    , getSyncStamps
    , getSyncStatus
    ) where

import ClassyPrelude.Yesod
import qualified Data.Aeson          as A
import qualified Data.Aeson.Key      as K
import qualified Data.Aeson.KeyMap   as KM
import qualified Data.Map.Strict     as M
import Data.Monoid                (Sum (..))
import Database.Persist.Sql       (rawExecute, rawExecuteCount, rawSql,
                                   Single (..))
import Data.Time.Clock.POSIX      (posixSecondsToUTCTime)
import Data.Time.Zones.Types      (TZ (..))
import qualified Data.Vector.Unboxed as U

import DateText
import Json                       (jsonDouble, jsonInt, jsonLookup, jsonText)
import Metric

-- | Current UTC time as an ISO-8601 string, e.g.
-- @2026-04-12T04:00:26.448555+00:00@ (microseconds, +00:00 offset).
nowIso :: MonadIO m => m Text
nowIso = formatIso <$> liftIO getCurrentTime

-- | The 'nowIso' format, which @saved_at@ and @asked_at@ are stored in. Being
-- fixed-width UTC, its text order is time order.
formatIso :: UTCTime -> Text
formatIso = pack . formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%S%6Q+00:00"

-- | Parse a stored @data_json@ string into an aeson Object. A row that fails to
-- parse (should not happen for our data) yields an empty object.
parseDataJson :: Text -> A.Object
parseDataJson t = case A.decodeStrict (encodeUtf8 t) of
    Just (A.Object o) -> o
    _                 -> KM.empty

-- | Merge day/score onto the parsed data_json object. The DB @score@ column
-- takes precedence over any @score@ inside data_json.
mergeRow :: DayText -> Maybe Double -> A.Object -> A.Value
mergeRow day mscore o =
    A.Object $ KM.insert "score" (maybe A.Null A.toJSON mscore)
             $ KM.insert "day" (A.toJSON day) o

upsertDailyMetric
    :: (MonadIO m)
    => DailyMetric -> DayText -> Maybe Double -> A.Value -> ReaderT SqlBackend m ()
upsertDailyMetric metric day score dataObj = do
    now <- nowIso
    let dataText = decodeUtf8 (toStrict (A.encode dataObj))
    rawExecute
        "INSERT OR REPLACE INTO daily_metrics (metric, day, score, data_json, synced_at) VALUES (?, ?, ?, ?, ?)"
        [ toPersistValue (dailyMetricName metric)
        , toPersistValue day
        , toPersistValue score
        , toPersistValue dataText
        , toPersistValue now
        ]

-- | Skips records missing timestamp or bpm; day is the timestamp's date part.
-- Returns the number of records processed.
upsertHeartrateBatch
    :: (MonadIO m) => Zone -> [(Text, Maybe Int)] -> ReaderT SqlBackend m Int
upsertHeartrateBatch zone records = do
    let valid = [ (ts, bpm) | (ts, Just bpm) <- records, not (null ts) ]
    forM_ valid $ \(ts, bpm) ->
        rawExecute
            "INSERT OR IGNORE INTO heartrate (timestamp, bpm, day) VALUES (?, ?, ?)"
            [ toPersistValue ts
            , toPersistValue bpm
            , toPersistValue (heartrateDay zone ts)
            ]
    return (length valid)

-- | The day a heart rate sample is filed under: its date in the zone. The API
-- sends UTC timestamps, so their own date would split the day at the zone's
-- offset (9:00 in Japan). One that does not parse keeps its own date.
heartrateDay :: Zone -> Text -> DayText
heartrateDay zone ts = maybe (DayText (take 10 ts)) (dayIn zone) (parseInstant ts)

-- | The @app_meta@ entry naming the zone the heart rate days are filed in.
heartrateZoneKey :: Text
heartrateZoneKey = "heartrate_day_zone"

-- | Re-file every heart rate sample under its day in the zone, unless that is
-- the zone they are already filed in. Run at start-up by everything that
-- writes heart rate, so that one sync never files rows in two zones. Returns
-- the rows re-filed, or 'Nothing' when nothing needed to be.
--
-- Rows from before this was introduced carry no marker and are filed by their
-- UTC date, so the first run re-files them all. Only @day@ changes, and it is
-- derived from @timestamp@, so running this again is always safe.
--
-- The work is one @UPDATE@ per span of the zone's history with a fixed UTC
-- offset, leaving SQLite to shift each timestamp, rather than a round trip per
-- row: there are millions of rows, but few spans (one for Asia/Tokyo since
-- 1951), each found through the timestamp index. That compares timestamps as
-- text, which holds for the @Z@-suffixed ones the API sends.
retagHeartrateDays
    :: (MonadIO m) => Zone -> ReaderT SqlBackend m (Maybe Int64)
retagHeartrateDays zone = do
    marked <- rawSql "SELECT value FROM app_meta WHERE name = ?"
                     [toPersistValue heartrateZoneKey]
    if [ v | Single v <- marked ] == [zoneName zone]
        then return Nothing
        else do
            counts <- forM (offsetSpans (zoneTZ zone)) $ \(from, to, offset) ->
                rawExecuteCount
                    "UPDATE heartrate SET day = date(timestamp, ?) WHERE timestamp >= ? AND timestamp < ? AND day <> date(timestamp, ?)"
                    [ toPersistValue (modifier offset), toPersistValue from
                    , toPersistValue to, toPersistValue (modifier offset) ]
            rawExecute
                "INSERT OR REPLACE INTO app_meta (name, value) VALUES (?, ?)"
                [toPersistValue heartrateZoneKey, toPersistValue (zoneName zone)]
            return (Just (sum counts))
  where
    modifier offset = tshow offset <> " seconds"

-- | A zone's history as @[from, to)@ spans of UTC timestamp text, each with
-- the offset (in seconds) in force throughout. The first span is open to the
-- past and the last to the future, where the zone data keeps its last offset.
--
-- This reads the transition table in 'Data.Time.Zones.Types', which the @tz@
-- package exports for this kind of use: its first entry is a 'minBound'
-- sentinel and each offset holds until the next entry.
offsetSpans :: TZ -> [(Text, Text, Int)]
offsetSpans tz =
    zip3 (map from starts) (map to (drop 1 starts) <> [openEnd]) (U.toList (_tzDiffs tz))
  where
    starts = U.toList (_tzTrans tz)
    from t | t == minBound = ""
           | otherwise     = stamp t
    to = stamp
    -- Above every timestamp, as "" is below every one.
    openEnd = "~"
    stamp = pack . formatTime defaultTimeLocale "%Y-%m-%dT%H:%M:%S"
          . posixSecondsToUTCTime . fromIntegral

updateSyncLog :: (MonadIO m) => Metric -> DayText -> ReaderT SqlBackend m ()
updateSyncLog metric lastDay = do
    now <- nowIso
    rawExecute
        "INSERT OR REPLACE INTO sync_log (metric, last_synced_day, last_synced_at) VALUES (?, ?, ?)"
        [toPersistValue (metricName metric), toPersistValue lastDay, toPersistValue now]

-- | When each metric was last written by a sync, in metric order. Every sync
-- path records its run here in the same transaction as its rows, so this
-- changes whenever the synced tables do and fingerprints derived results
-- (see 'getMonthlyMeans') cheaply, across processes as well.
getSyncStamps :: (MonadIO m) => ReaderT SqlBackend m [(Text, Maybe Text)]
getSyncStamps = do
    rows <- rawSql "SELECT metric, last_synced_at FROM sync_log ORDER BY metric" []
    return [ (m, at) | (Single m, Single at) <- rows ]

getLastSyncedDay :: (MonadIO m) => Metric -> ReaderT SqlBackend m (Maybe DayText)
getLastSyncedDay metric = do
    rows <- rawSql
        "SELECT last_synced_day FROM sync_log WHERE metric = ?"
        [toPersistValue (metricName metric)]
    return $ unSingle <$> headMay rows

getDailyMetrics
    :: (MonadIO m) => DailyMetric -> DateRange -> ReaderT SqlBackend m [A.Value]
getDailyMetrics metric (DateRange start end) = do
    rows <- rawSql
        "SELECT day, score, data_json FROM daily_metrics WHERE metric = ? AND day >= ? AND day <= ? ORDER BY day"
        [toPersistValue (dailyMetricName metric), toPersistValue start, toPersistValue end]
    return [ mergeRow day score (parseDataJson dj)
           | (Single day, Single score, Single dj) <- rows ]

-- | Group values by key, keeping each key's values in their input order.
-- Folding the reversed input and prepending is linear, where appending with
-- @M.fromListWith (flip (++))@ would rewalk each key's list on every insert.
groupInOrder :: Ord k => [(k, v)] -> Map k [v]
groupInOrder kvs = M.fromListWith (++) [ (k, [v]) | (k, v) <- reverse kvs ]

getDailyMetricsBulk
    :: (MonadIO m)
    => [DailyMetric] -> DateRange
    -> ReaderT SqlBackend m (Map DailyMetric [A.Value])
getDailyMetricsBulk metrics (DateRange start end)
    | null metrics = return mempty
    | otherwise = do
        let placeholders = intercalate "," (map (const "?") metrics)
            sql = "SELECT metric, day, score, data_json FROM daily_metrics WHERE metric IN ("
                  <> placeholders
                  <> ") AND day >= ? AND day <= ? ORDER BY metric, day"
        rows <- rawSql sql
            (map (toPersistValue . dailyMetricName) metrics
                ++ [toPersistValue start, toPersistValue end])
        -- The query is ordered by (metric, day), so each metric keeps its
        -- rows in day order. Union with the all-metrics map (left-biased)
        -- gives metrics without rows an empty list.
        let byMetric = groupInOrder
                [ (metric, mergeRow day score (parseDataJson dj))
                | (Single name, Single day, Single score, Single dj) <- rows
                , Just metric <- [parseDailyMetric name] ]
        return $ M.union byMetric (M.fromList [ (m, []) | m <- metrics ])

getHeartrate
    :: (MonadIO m) => DateRange -> ReaderT SqlBackend m [A.Value]
getHeartrate (DateRange start end) = do
    rows <- rawSql
        "SELECT timestamp, bpm FROM heartrate WHERE day >= ? AND day <= ? ORDER BY timestamp"
        [toPersistValue start, toPersistValue end]
    return [ A.object ["timestamp" A..= (ts :: Text), "bpm" A..= (bpm :: Int)]
           | (Single ts, Single bpm) <- rows ]

-- sleep periods ----------------------------------------------------------

-- | The fields of a sleep period the JSON API exposes. A stored record is
-- ~3KB, most of it the 30-second phase and movement strings that no chart
-- reads, so reads project it down. The 5-minute @hrv@ / @heart_rate@ series
-- the hypnogram overlays are the bulk of what is left. The whole record stays
-- in @data_json@, so widening this list later needs no re-sync.
sleepPeriodFields :: [Text]
sleepPeriodFields =
    [ "id", "day", "type", "period"
    , "bedtime_start", "bedtime_end"
    , "sleep_phase_5_min"
    , "deep_sleep_duration", "light_sleep_duration", "rem_sleep_duration"
    , "awake_time", "total_sleep_duration", "time_in_bed"
    , "efficiency", "latency"
    , "average_hrv", "average_heart_rate", "lowest_heart_rate", "average_breath"
    , "hrv", "heart_rate"
    ]

-- | Period types the charts ignore: @deleted@ is the tombstone for a sleep the
-- user removed, and @rest@ is a detection the user rejected as "not asleep"
-- (Oura leaves it out of the daily scores too).
hiddenSleepTypes :: [Text]
hiddenSleepTypes = ["deleted", "rest"]

-- | SQL condition keeping the periods the Oura app counts as sleep. The API
-- also returns short detections (mostly a few minutes asleep) that the app
-- shows neither as a nap nor in the day's totals; those are the ones whose
-- @sleep_score_delta@ is null. A long sleep always counts: older records and
-- a night not yet scored carry a null delta too.
countedSleepCondition :: Text
countedSleepCondition =
    "(type = 'long_sleep' OR json_extract(data_json, '$.sleep_score_delta') IS NOT NULL)"

-- | New in the Haskell port. Skips records without an id or day. Keyed on
-- the Oura document id rather than the day, because one day holds several
-- periods (a long sleep plus naps). Returns the number of records written.
upsertSleepPeriods :: (MonadIO m) => [A.Value] -> ReaderT SqlBackend m Int
upsertSleepPeriods records = do
    now <- nowIso
    let valid = [ (ouraId, day, r)
                | r <- records
                , Just ouraId <- [jsonText =<< jsonLookup "id" r]
                , Just day    <- [jsonText =<< jsonLookup "day" r] ]
    forM_ valid $ \(ouraId, day, r) ->
        rawExecute
            "INSERT OR REPLACE INTO sleep_periods (id, day, bedtime_start, bedtime_end, type, data_json, synced_at) VALUES (?, ?, ?, ?, ?, ?, ?)"
            [ toPersistValue ouraId
            , toPersistValue day
            , toPersistValue (strOrEmpty "bedtime_start" r)
            , toPersistValue (strOrEmpty "bedtime_end" r)
            , toPersistValue (strOrEmpty "type" r)
            , toPersistValue (decodeUtf8 (toStrict (A.encode r)))
            , toPersistValue now
            ]
    return (length valid)
  where
    strOrEmpty k r = fromMaybe "" (jsonText =<< jsonLookup k r)

-- | New in the Haskell port. Ordered by bedtime_start so the periods of one
-- night come back in the order they happened, whatever their @period@ index says.
getSleepPeriods
    :: (MonadIO m) => DateRange -> ReaderT SqlBackend m [A.Value]
getSleepPeriods (DateRange start end) = do
    rows <- rawSql
        ("SELECT data_json FROM sleep_periods WHERE day >= ? AND day <= ? AND type NOT IN ("
            <> intercalate "," (map (const "?") hiddenSleepTypes)
            <> ") AND " <> countedSleepCondition <> " ORDER BY bedtime_start")
        ([toPersistValue start, toPersistValue end]
            ++ map toPersistValue hiddenSleepTypes)
    return [ projectSleepPeriod (parseDataJson dj) | Single dj <- rows ]

-- | Narrow a stored record to 'sleepPeriodFields'.
projectSleepPeriod :: A.Object -> A.Value
projectSleepPeriod =
    A.Object . KM.filterWithKey (\k _ -> K.toText k `elem` sleepPeriodFields)

-- | The long sleep if the day has one, otherwise its longest period by time in
-- bed (the first of equals). A late nap is never the night's sleep, so a day
-- holding nothing else has no main period. Mirrors @mainPeriod@ in
-- static/helpers.js.
mainSleepPeriod :: [A.Value] -> Maybe A.Value
mainSleepPeriod rows =
    find ((== Just "long_sleep") . sleepType) candidates
        <|> headMay (sortOn (Down . periodSeconds "time_in_bed") candidates)
  where
    sleepType = jsonText <=< jsonLookup "type"
    candidates = filter ((/= Just "late_nap") . sleepType) rows

periodSeconds :: Text -> A.Value -> Int
periodSeconds f r = fromMaybe 0 (jsonInt =<< jsonLookup f r)

-- events ------------------------------------------------------------------

-- | The day an event record is filed under: the day it starts on. Tags carry
-- a start_day (and an optional end_day) rather than a day.
eventDay :: EventKind -> A.Value -> Maybe DayText
eventDay kind r = DayText <$> (jsonText =<< jsonLookup field r)
  where
    field = case kind of
        Tags     -> "start_day"
        Workouts -> "day"
        Sessions -> "day"

-- | Store the events of one kind fetched for a range, replacing what the range
-- held before. A tag deleted in the Oura app is simply missing from the next
-- fetch, so upserting alone would keep it forever. The fetch returns the
-- events starting on the range's days, the same ones the delete covers.
-- Skips records without an id or day; returns the number written.
replaceEvents
    :: (MonadIO m) => EventKind -> DateRange -> [A.Value] -> ReaderT SqlBackend m Int
replaceEvents kind (DateRange start end) records = do
    now <- nowIso
    rawExecute
        "DELETE FROM oura_events WHERE kind = ? AND day >= ? AND day <= ?"
        [toPersistValue (eventKindName kind), toPersistValue start, toPersistValue end]
    let valid = [ (ouraId, day, r)
                | r <- records
                , Just ouraId <- [jsonText =<< jsonLookup "id" r]
                , Just day    <- [eventDay kind r] ]
    forM_ valid $ \(ouraId, day, r) ->
        rawExecute
            "INSERT OR REPLACE INTO oura_events (kind, id, day, data_json, synced_at) VALUES (?, ?, ?, ?, ?)"
            [ toPersistValue (eventKindName kind)
            , toPersistValue ouraId
            , toPersistValue day
            , toPersistValue (decodeUtf8 (toStrict (A.encode r)))
            , toPersistValue now
            ]
    return (length valid)

-- | The fields left out of event reads: a session's 5-second heart rate, HRV
-- and motion series, which nothing draws.
eventSeriesFields :: [Text]
eventSeriesFields = ["heart_rate", "heart_rate_variability", "motion_count"]

-- | The events of one kind touching the range, in the order they started. A
-- tag spanning several days counts from its start_day through its end_day,
-- so one that began before the range still shows.
getEvents
    :: (MonadIO m) => EventKind -> DateRange -> ReaderT SqlBackend m [A.Value]
getEvents kind (DateRange start end) = do
    rows <- rawSql
        "SELECT data_json FROM oura_events WHERE kind = ? AND day <= ? AND COALESCE(json_extract(data_json, '$.end_day'), day) >= ? ORDER BY day, COALESCE(json_extract(data_json, '$.start_time'), json_extract(data_json, '$.start_datetime'))"
        [toPersistValue (eventKindName kind), toPersistValue end, toPersistValue start]
    return [ A.Object (KM.filterWithKey (\k _ -> K.toText k `notElem` eventSeriesFields)
                                        (parseDataJson dj))
           | Single dj <- rows ]

-- | Every kind of event touching the range, keyed by kind name.
getAllEvents :: (MonadIO m) => DateRange -> ReaderT SqlBackend m (Map Text [A.Value])
getAllEvents range = M.fromList <$>
    forM allEventKinds (\k -> (,) (eventKindName k) <$> getEvents k range)

-- monthly means -----------------------------------------------------------

-- | The series of the long-term view that are one value per row of a daily
-- metric: the name it is served under, the metric, and the SQL expression
-- for the value.
monthlyDailySeries :: [(Text, DailyMetric, Text)]
monthlyDailySeries =
    [ ("readiness", Readiness, "score")
    , ("sleep", Sleep, "score")
    , ("activity", Activity, "score")
    , ("steps", Activity, "json_extract(data_json, '$.steps')")
    , ("stress_high", Stress, "json_extract(data_json, '$.stress_high')")
    ]

-- | The per-night vitals of the long-term view, read off each day's main
-- sleep period.
monthlySleepFields :: [Text]
monthlySleepFields = ["average_hrv", "lowest_heart_rate"]

-- | Each calendar month's mean of the given daily values, with the number of
-- days behind it, in month order.
monthlyMeans :: [(DayText, Double)] -> [A.Value]
monthlyMeans values =
    [ A.object ["month" A..= month, "mean" A..= (total / fromIntegral n), "days" A..= n]
    | (month, (Sum total, Sum n)) <- M.toList byMonth ]
  where
    byMonth :: Map Text (Sum Double, Sum Int)
    byMonth = M.fromListWith (<>)
        [ (take 7 (unDayText day), (Sum v, Sum 1)) | (day, v) <- values ]

-- | The monthly means of every series of the long-term view over all stored
-- days, keyed by series name. A month without a value for a series is absent
-- from its list.
getMonthlyMeans :: (MonadIO m) => ReaderT SqlBackend m (Map Text [A.Value])
getMonthlyMeans = map monthlyMeans <$> getLongTermSeries Nothing

-- | The daily values of every series of the long-term view, keyed by series
-- name, over a range, or every stored day without one. Every series is
-- present, with an empty list when it has no value in the range.
getLongTermSeries
    :: (MonadIO m)
    => Maybe DateRange -> ReaderT SqlBackend m (Map Text [(DayText, Double)])
getLongTermSeries range = do
    let (rangeSql, rangeParams) = dayRangeCondition range
    daily <- forM monthlyDailySeries $ \(name, metric, expr) -> do
        rows <- rawSql
            ("SELECT day, CAST(" <> expr <> " AS REAL) FROM daily_metrics WHERE metric = ? AND "
                <> expr <> " IS NOT NULL" <> rangeSql)
            (toPersistValue (dailyMetricName metric) : rangeParams)
        return (name, [ (day, v) | (Single day, Single v) <- rows ])
    nights <- mainSleepPeriods range
    let vitals = [ (f, [ (day, v) | (day, p) <- nights
                                  , Just v <- [jsonDouble =<< jsonLookup f p] ])
                 | f <- monthlySleepFields ]
    return $ M.fromList (daily ++ vitals)

-- | An SQL condition on the @day@ column (with a leading @AND@) and its
-- parameters, or nothing without a range.
dayRangeCondition :: Maybe DateRange -> (Text, [PersistValue])
dayRangeCondition Nothing = ("", [])
dayRangeCondition (Just (DateRange start end)) =
    (" AND day >= ? AND day <= ?", [toPersistValue start, toPersistValue end])

-- | Each day's main sleep period, over a range or every stored day, narrowed
-- to what picking it and 'monthlySleepFields' need. The whole records hold
-- the 5-minute series, so the fields are extracted in SQL rather than
-- decoding each one here.
mainSleepPeriods
    :: (MonadIO m) => Maybe DateRange -> ReaderT SqlBackend m [(DayText, A.Value)]
mainSleepPeriods range = do
    let fields = "type" : "time_in_bed" : monthlySleepFields
        extract f = "'" <> f <> "', json_extract(data_json, '$." <> f <> "')"
        (rangeSql, rangeParams) = dayRangeCondition range
    rows <- rawSql
        ("SELECT day, json_object(" <> intercalate ", " (map extract fields)
            <> ") FROM sleep_periods WHERE type NOT IN ("
            <> intercalate "," (map (const "?") hiddenSleepTypes)
            <> ") AND " <> countedSleepCondition <> rangeSql <> " ORDER BY bedtime_start")
        (map toPersistValue hiddenSleepTypes ++ rangeParams)
    -- Ordered by bedtime_start, so each day's periods keep the order
    -- 'mainSleepPeriod' breaks ties by.
    let byDay = groupInOrder
            [ (day, A.Object (parseDataJson p)) | (Single day, Single p) <- rows ]
    return [ (day, p) | (day, ps) <- M.toList byDay, Just p <- [mainSleepPeriod ps] ]

-- | Save an advice and return its @saved_at@, which names it from then on.
saveAdvice
    :: (MonadIO m) => DayText -> DayText -> Text -> ReaderT SqlBackend m Text
saveAdvice periodStart periodEnd content = do
    now <- nowIso
    rawExecute
        "INSERT INTO advice_history (saved_at, period_start, period_end, content) VALUES (?, ?, ?, ?)"
        [ toPersistValue now
        , toPersistValue periodStart
        , toPersistValue periodEnd
        , toPersistValue content
        ]
    return now

-- | The days advice was saved on, in the zone, each with its latest advice.
getAdviceDates :: (MonadIO m) => Zone -> ReaderT SqlBackend m [A.Value]
getAdviceDates zone = do
    rows <- rawSql
        "SELECT saved_at, period_start, period_end FROM advice_history ORDER BY saved_at"
        []
    -- In saved_at order, so a later advice replaces an earlier one that day.
    let latest = M.fromList
            [ (savedDay savedAt, (savedAt, ps, pe))
            | (Single savedAt, Single ps, Single pe) <- rows ]
    return [ A.object
                [ "day"          A..= day
                , "saved_at"     A..= (savedAt :: Text)
                , "period_start" A..= (ps :: Text)
                , "period_end"   A..= (pe :: Text)
                ]
           | (day, (savedAt, ps, pe)) <- M.toList latest ]
  where
    savedDay savedAt =
        maybe (DayText (take 10 savedAt)) (dayIn zone) (parseInstant savedAt)

-- | A saved advice entry, for the prompt and the comparison of a later one.
data SavedAdvice = SavedAdvice
    { savedAdviceAt      :: Text
    , savedAdvicePeriod  :: DateRange
    , savedAdviceContent :: Text
    } deriving (Eq, Show)

-- | The latest advice saved strictly before the given @saved_at@: what a new
-- advice (bounded by 'nowIso') or a saved one follows on from.
getAdviceBefore
    :: (MonadIO m) => Text -> ReaderT SqlBackend m (Maybe SavedAdvice)
getAdviceBefore savedAt = do
    rows <- rawSql
        "SELECT saved_at, period_start, period_end, content FROM advice_history WHERE saved_at < ? ORDER BY saved_at DESC LIMIT 1"
        [toPersistValue savedAt]
    return $ savedAdviceRow <$> headMay rows

-- | The advice saved at exactly the given @saved_at@.
getAdviceAt :: (MonadIO m) => Text -> ReaderT SqlBackend m (Maybe SavedAdvice)
getAdviceAt savedAt = do
    rows <- rawSql
        "SELECT saved_at, period_start, period_end, content FROM advice_history WHERE saved_at = ? LIMIT 1"
        [toPersistValue savedAt]
    return $ savedAdviceRow <$> headMay rows

savedAdviceRow
    :: (Single Text, Single DayText, Single DayText, Single Text) -> SavedAdvice
savedAdviceRow (Single at, Single ps, Single pe, Single content) =
    SavedAdvice at (DateRange ps pe) content

-- | Every advice saved on a day in the zone, oldest first; pressing Advice
-- again the same day adds an entry rather than replacing the earlier one.
getAdviceForDate
    :: (MonadIO m) => Zone -> DayText -> ReaderT SqlBackend m [SavedAdvice]
getAdviceForDate zone day =
    map savedAdviceRow <$> rawSql
        "SELECT saved_at, period_start, period_end, content FROM advice_history WHERE saved_at >= ? AND saved_at < ? ORDER BY saved_at"
        [ toPersistValue (formatIso (dayStartUtc zone day))
        , toPersistValue (formatIso (dayStartUtc zone (addDaysT 1 day))) ]

-- | A follow-up question asked about a saved advice, and its answer.
data Followup = Followup
    { followupAskedAt  :: Text
    , followupQuestion :: Text
    , followupAnswer   :: Text
    } deriving (Eq, Show)

-- | Save a follow-up on the advice saved at @adviceSavedAt@ and return its
-- @asked_at@.
saveFollowup
    :: (MonadIO m) => Text -> Text -> Text -> ReaderT SqlBackend m Text
saveFollowup adviceSavedAt question answer = do
    now <- nowIso
    rawExecute
        "INSERT INTO advice_followups (advice_saved_at, asked_at, question, answer) VALUES (?, ?, ?, ?)"
        [ toPersistValue adviceSavedAt, toPersistValue now
        , toPersistValue question, toPersistValue answer ]
    return now

-- | The follow-ups on the advice saved at @adviceSavedAt@, oldest first.
getFollowups :: (MonadIO m) => Text -> ReaderT SqlBackend m [Followup]
getFollowups adviceSavedAt = do
    rows <- rawSql
        "SELECT asked_at, question, answer FROM advice_followups WHERE advice_saved_at = ? ORDER BY asked_at"
        [toPersistValue adviceSavedAt]
    return [ Followup at q a | (Single at, Single q, Single a) <- rows ]

-- | The mean score of each metric over a range, skipping days without one.
-- A metric with no scored day in the range is absent from the map.
getScoreAverages
    :: (MonadIO m)
    => [DailyMetric] -> DateRange -> ReaderT SqlBackend m (Map DailyMetric Double)
getScoreAverages metrics (DateRange start end) = do
    rows <- rawSql
        ("SELECT metric, AVG(score) FROM daily_metrics WHERE metric IN ("
            <> intercalate "," (map (const "?") metrics)
            <> ") AND day >= ? AND day <= ? AND score IS NOT NULL GROUP BY metric")
        (map (toPersistValue . dailyMetricName) metrics
            ++ [toPersistValue start, toPersistValue end])
    return $ M.fromList
        [ (m, avg) | (Single name, Single avg) <- rows, Just m <- [parseDailyMetric name] ]

getSyncStatus :: (MonadIO m) => ReaderT SqlBackend m A.Value
getSyncStatus = do
    entries <- forM syncStatusMetrics $ \metric -> do
        logRow <- rawSql
            "SELECT last_synced_day, last_synced_at FROM sync_log WHERE metric = ?"
            [toPersistValue (metricName metric)]
        cnt <- case metric of
            HeartrateSeries   -> countRaw "SELECT COUNT(*) FROM heartrate" []
            SleepPeriodSeries -> countRaw "SELECT COUNT(*) FROM sleep_periods" []
            EventSeries kind ->
                countRaw "SELECT COUNT(*) FROM oura_events WHERE kind = ?"
                         [toPersistValue (eventKindName kind)]
            Daily daily ->
                countRaw "SELECT COUNT(*) FROM daily_metrics WHERE metric = ?"
                         [toPersistValue (dailyMetricName daily)]
        let (lastDay, lastAt) = maybe (Nothing, Nothing)
                (\(Single ld, Single la) -> (ld, la)) (headMay logRow)
        return (metricName metric, A.object
            [ "last_day"       A..= (lastDay :: Maybe Text)
            , "last_synced_at" A..= (lastAt :: Maybe Text)
            , "rows"           A..= (cnt :: Int)
            ])
    return $ A.toJSON (M.fromList entries)
  where
    countRaw sql params = do
        rs <- rawSql sql params
        return $ maybe 0 unSingle (headMay rs)
