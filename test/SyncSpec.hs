{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE FlexibleContexts  #-}

-- | Sync tests. The OuraClient is a recording stub: it returns configured
-- records and captures the (metric, start, end) of every call so tests can
-- assert on fetched ranges.
module SyncSpec (spec) where

import ClassyPrelude
import Test.Hspec
import Database.Persist.Sqlite (runSqlite, runMigrationSilent)
import Database.Persist.Sql    (SqlPersistT, rawExecute, toPersistValue)
import qualified Data.Aeson as A
import qualified Data.Aeson.Key as K
import qualified Data.Aeson.Types as AT
import qualified Data.Aeson.KeyMap as KM
import Data.Aeson ((.=))
import qualified Data.Map.Strict as M
import Data.Time.Calendar (diffDays)

import DateText
import Metric
import Model (migrateAll)
-- Db and Oura both name their sleep-period, heartrate and event reads the same
-- way; the Oura ones win here so the client stubs can be written as record
-- updates.
import Db hiding (getEvents, getHeartrate, getSleepPeriods)
import qualified Db
import Oura
import Sync
import Zones (newYork, tokyo, utcZone)

runMem action = runSqlite ":memory:" $ do
    _ <- runMigrationSilent migrateAll
    action

-- | A stub client that returns fixed daily/heartrate records and records the
-- (metric, range) of each call into the given IORef.
stubClient
    :: IORef [(Text, DateRange)]
    -> [A.Value] -> [A.Value] -> OuraClient
stubClient ref daily heartrate = stubClientWithSleep ref daily heartrate []

-- | 'stubClient' plus fixed sleep period records.
stubClientWithSleep
    :: IORef [(Text, DateRange)]
    -> [A.Value] -> [A.Value] -> [A.Value] -> OuraClient
stubClientWithSleep ref daily heartrate sleepPeriods = OuraClient
    { getDailySleep             = rec "sleep" daily
    , getDailyReadiness         = rec "readiness" daily
    , getDailyActivity          = rec "activity" daily
    , getDailyStress            = rec "stress" daily
    , getDailySpo2              = rec "spo2" daily
    , getDailyResilience        = rec "resilience" daily
    , getDailyCardiovascularAge = rec "cardiovascular_age" daily
    , getVO2Max                 = rec "vo2_max" daily
    , getSleepTime              = rec "sleep_time" daily
    , getHeartrate              = rec "heartrate" heartrate
    , getSleepPeriods           = rec "sleep_periods" sleepPeriods
    , getEvents                 = \kind -> rec (eventKindName kind) []
    }
  where
    rec metric records range = do
        modifyIORef' ref (++ [(metric, range)])
        return records

-- | A client whose sleep period fetch raises an OuraError.
erroringSleepPeriodClient :: OuraClient
erroringSleepPeriodClient = stubClientPure
    { getSleepPeriods = \_ -> throwIO (OuraError (Just 401) "Unauthorized") }

-- | A minimal sleep period record: the sync only reads id, day, bedtime and
-- type off it, and stores the rest verbatim.
sleepPeriodRec :: Text -> Text -> A.Value
sleepPeriodRec ouraId day = obj
    [ "id" .= ouraId
    , "day" .= day
    , "type" .= ("long_sleep" :: Text)
    , "bedtime_start" .= (day <> "T01:00:00+09:00")
    , "bedtime_end" .= (day <> "T08:00:00+09:00")
    ]

-- | A client whose sleep fetch raises an OuraError.
erroringSleepClient :: OuraClient
erroringSleepClient =
    let base = stubClientPure
    in base { getDailySleep = \_ -> throwIO (OuraError (Just 401) "Unauthorized") }

stubClientPure :: OuraClient
stubClientPure = OuraClient
    { getDailySleep = c, getDailyReadiness = c, getDailyActivity = c
    , getDailyStress = c, getDailySpo2 = c, getDailyResilience = c
    , getDailyCardiovascularAge = c, getVO2Max = c, getSleepTime = c, getHeartrate = c
    , getSleepPeriods = c, getEvents = const c }
  where c _ = return []

-- | A client returning fixed events of each kind and recording the calls.
eventClient :: IORef [(Text, DateRange)] -> [(EventKind, [A.Value])] -> OuraClient
eventClient ref events = stubClientPure
    { getEvents = \kind range -> do
        modifyIORef' ref (++ [(eventKindName kind, range)])
        return (fromMaybe [] (lookup kind events)) }

-- | A tag record as enhanced_tag returns it: dated by start_day.
tagRec :: Text -> Text -> Maybe Text -> A.Value
tagRec ouraId startDay endDay = obj
    [ "id" .= ouraId
    , "tag_type_code" .= ("tag_sleep_alcohol" :: Text)
    , "start_day" .= startDay
    , "end_day" .= endDay
    , "start_time" .= (startDay <> "T21:00:00+09:00")
    ]

callsFor :: Text -> [(Text, DateRange)] -> [DateRange]
callsFor metric calls = [ range | (m, range) <- calls, m == metric ]

obj :: [AT.Pair] -> A.Value
obj = A.object

spec :: Spec
spec = do
    describe "dayBoundary" $ do
        it "asks for a day in the zone, in UTC" $ do
            dayBoundary tokyo "2024-01-14" False `shouldBe` "2024-01-13T15:00:00Z"
            dayBoundary tokyo "2024-01-14" True `shouldBe` "2024-01-14T14:59:59Z"

        it "covers the 23 hours of the day DST starts" $ do
            dayBoundary newYork "2024-03-10" False `shouldBe` "2024-03-10T05:00:00Z"
            dayBoundary newYork "2024-03-10" True `shouldBe` "2024-03-11T03:59:59Z"

    describe "find_missing_range" $ do
        it "no history returns default start" $ do
            r <- runMem $ findMissingRange "2024-01-31" (Daily Sleep) "2024-01-31"
            r `shouldBe` Just (DateRange defaultStart "2024-01-31")

        it "incremental returns day after last synced" $ do
            r <- runMem $ do
                updateSyncLog (Daily Sleep) "2024-01-10"
                findMissingRange "2024-01-31" (Daily Sleep) "2024-01-31"
            r `shouldBe` Just (DateRange "2024-01-11" "2024-01-31")

        -- The fetch start is min(refetchStart, nextDay), where
        -- refetchStart = today - 6.
        it "returns Nothing when refetch window is past the capped end" $ do
            -- requested_end far in the past → refetch_start (today-6) > end.
            r <- runMem $ do
                updateSyncLog (Daily Sleep) "2024-01-31"
                findMissingRange "2024-01-31" (Daily Sleep) "2024-01-10"
            r `shouldBe` Nothing

        it "up-to-date today still refetches the 7-day window" $ do
            r <- runMem $ do
                updateSyncLog (Daily Sleep) "2024-01-31"
                findMissingRange "2024-01-31" (Daily Sleep) "2024-01-31"
            r `shouldBe` Just (DateRange "2024-01-25" "2024-01-31")

        it "caps end at today" $ do
            r <- runMem $ findMissingRange "2024-01-15" (Daily Sleep) "2024-01-31"
            (rangeEnd <$> r) `shouldBe` Just "2024-01-15"

    describe "extract_score" $ do
        let n x = Just (A.Number x)
        it "sleep score" $ extractScore Sleep (obj ["score" .= (85 :: Int)]) `shouldBe` n 85
        it "readiness score" $ extractScore Readiness (obj ["score" .= (72 :: Int)]) `shouldBe` n 72
        it "activity score" $ extractScore Activity (obj ["score" .= (60 :: Int)]) `shouldBe` n 60
        it "stress high" $ extractScore Stress (obj ["stress_high" .= (5000 :: Int)]) `shouldBe` n 5000
        it "spo2 nested average" $
            extractScore Spo2 (obj ["spo2_percentage" .= obj ["average" .= (98.5 :: Double)]]) `shouldBe` n 98.5
        it "spo2 scalar" $
            extractScore Spo2 (obj ["spo2_percentage" .= (97.0 :: Double)]) `shouldBe` n 97.0
        it "resilience solid" $ extractScore Resilience (obj ["level" .= ("solid" :: Text)]) `shouldBe` n 3
        it "resilience exceptional" $ extractScore Resilience (obj ["level" .= ("exceptional" :: Text)]) `shouldBe` n 5
        it "resilience unknown" $ extractScore Resilience (obj ["level" .= ("unknown" :: Text)]) `shouldBe` Nothing
        it "cardiovascular_age" $ extractScore CardiovascularAge (obj ["vascular_age" .= (35 :: Int)]) `shouldBe` n 35
        it "temperature deviation" $ extractScore Temperature (obj ["temperature_deviation" .= (0.2 :: Double)]) `shouldBe` n 0.2
        it "sleep_time has no score" $ extractScore SleepTime (obj ["recommendation" .= ("earlier_bedtime" :: Text)]) `shouldBe` Nothing
        it "vo2_max" $ extractScore VO2Max (obj ["vo2_max" .= (45 :: Int)]) `shouldBe` n 45

    describe "sync_daily_metric" $ do
        it "writes records" $ do
            (count, rows) <- runMem $ do
                ref <- newIORef []
                let client = stubClient ref
                        [obj ["day" .= ("2024-01-01" :: Text), "score" .= (80 :: Int)]
                        , obj ["day" .= ("2024-01-02" :: Text), "score" .= (85 :: Int)]] []
                c <- syncDailyMetric client Sleep (DateRange "2024-01-01" "2024-01-02")
                rs <- getDailyMetrics Sleep (DateRange "2024-01-01" "2024-01-02")
                return (c, rs)
            count `shouldBe` 2
            length rows `shouldBe` 2

        it "skips records without day" $ do
            count <- runMem $ do
                ref <- newIORef []
                let client = stubClient ref
                        [obj ["score" .= (80 :: Int)]
                        , obj ["day" .= ("2024-01-02" :: Text), "score" .= (85 :: Int)]] []
                syncDailyMetric client Sleep (DateRange "2024-01-01" "2024-01-02")
            count `shouldBe` 1

        it "extracts temperature from readiness" $ do
            rows <- runMem $ do
                ref <- newIORef []
                let client = stubClient ref
                        [obj [ "day" .= ("2024-01-01" :: Text), "score" .= (75 :: Int)
                             , "temperature_deviation" .= (0.3 :: Double)
                             , "temperature_trend_deviation" .= (0.1 :: Double)
                             , "contributors" .= obj ["body_temperature" .= (80 :: Int)] ]] []
                _ <- syncDailyMetric client Readiness (DateRange "2024-01-01" "2024-01-01")
                getDailyMetrics Temperature (DateRange "2024-01-01" "2024-01-01")
            length rows `shouldBe` 1
            (fieldOf "temperature_deviation" =<< headMay rows) `shouldBe` Just (A.Number 0.3)

    describe "run_sync" $ do
        it "returns a summary" $ do
            result <- runMem $ do
                ref <- newIORef []
                runSync utcZone "2024-01-31" (stubClient ref [] []) Nothing Nothing Nothing 0
            -- Both maps present (SyncResult has synced + errors)
            M.null (syncErrors result) `shouldBe` True

        it "skips the temperature metric" $ do
            result <- runMem $ do
                ref <- newIORef []
                runSync utcZone "2024-01-31" (stubClient ref [] []) Nothing Nothing (Just [Daily Temperature, Daily Sleep]) 0
            M.member (Daily Temperature) (syncedCounts result) `shouldBe` False
            M.member (Daily Sleep) (syncedCounts result) `shouldBe` True

        it "requested_start overrides incremental" $ do
            calls <- runMem $ do
                updateSyncLog (Daily Sleep) "2024-01-20"
                ref <- newIORef []
                _ <- runSync utcZone "2024-01-31" (stubClient ref
                        [obj ["day" .= ("2024-01-10" :: Text), "score" .= (80 :: Int)]] [])
                        (Just "2024-01-10") Nothing (Just [Daily Sleep]) 0
                readIORef ref
            callsFor "sleep" calls `shouldBe` [DateRange "2024-01-10" "2024-01-31"]

        it "captures API errors" $ do
            result <- runMem $
                runSync utcZone "2024-01-31" erroringSleepClient Nothing Nothing (Just [Daily Sleep]) 0
            M.member (Daily Sleep) (syncErrors result) `shouldBe` True
            M.findWithDefault 0 (Daily Sleep) (syncedCounts result) `shouldBe` 0

        it "heartrate window capped at 30 days" $ do
            calls <- runMem $ do
                ref <- newIORef []
                _ <- runSync utcZone "2024-01-31" (stubClient ref [] []) Nothing Nothing (Just [HeartrateSeries]) 0
                readIORef ref
            forM_ (callsFor "heartrate" calls) $ \(DateRange s e) ->
                diffDaysT e s `shouldSatisfy` (<= 29)

        it "heartrate loops to cover full range" $ do
            calls <- runMem $ do
                ref <- newIORef []
                _ <- runSync utcZone "2024-03-31" (stubClient ref [] []) Nothing Nothing (Just [HeartrateSeries]) 0
                readIORef ref
            let hr = callsFor "heartrate" calls
            length hr `shouldSatisfy` (> 1)
            (rangeEnd <$> headMay hr) `shouldBe` Just "2024-03-31"

    describe "backfill_ranges" $ do
        it "all missing is one gap" $ do
            ranges <- runMem $ backfillRanges (Daily Sleep) 7 "2024-01-10"
            ranges `shouldBe` [DateRange "2024-01-04" "2024-01-10"]

        it "no gaps returns only today" $ do
            ranges <- runMem $ do
                forM_ [0..6] $ \i -> do
                    let day = addDaysT' (i - 6) "2024-01-10"
                    upsertDailyMetric Sleep day (Just 80) (obj ["day" .= day])
                backfillRanges (Daily Sleep) 7 "2024-01-10"
            ranges `shouldBe` [DateRange "2024-01-10" "2024-01-10"]

        it "single gap in middle" $ do
            ranges <- runMem $ do
                forM_ [0..6] $ \i -> do
                    let day = addDaysT' (i - 6) "2024-01-10"
                    when (day /= "2024-01-07" && day /= "2024-01-08") $
                        upsertDailyMetric Sleep day (Just 80) (obj ["day" .= day])
                backfillRanges (Daily Sleep) 7 "2024-01-10"
            ranges `shouldBe` [DateRange "2024-01-07" "2024-01-08", DateRange "2024-01-10" "2024-01-10"]

        it "heartrate always full window" $ do
            ranges <- runMem $ do
                forM_ [0..6] $ \i -> do
                    let day = addDaysT' (i - 6) "2024-01-10"
                    when (day /= "2024-01-09") $
                        insertHr (unDayText day <> "T00:00:00") 60 day
                backfillRanges HeartrateSeries 7 "2024-01-10"
            ranges `shouldBe` [DateRange "2024-01-04" "2024-01-10"]

    describe "run_sync with backfill" $ do
        it "fetches missing days" $ do
            (calls, result) <- runMem $ do
                forM_ [0..6] $ \i -> do
                    let day = addDaysT' (i - 6) "2024-01-10"
                    when (day /= "2024-01-08") $
                        upsertDailyMetric Sleep day (Just 80) (obj ["day" .= day])
                updateSyncLog (Daily Sleep) "2024-01-09"
                ref <- newIORef []
                res <- runSync utcZone "2024-01-10" (stubClient ref
                        [ obj ["day" .= ("2024-01-08" :: Text), "score" .= (75 :: Int)]
                        , obj ["day" .= ("2024-01-10" :: Text), "score" .= (80 :: Int)] ] [])
                        Nothing Nothing (Just [Daily Sleep]) 7
                cs <- readIORef ref
                return (cs, res)
            let ranges = callsFor "sleep" calls
            ranges `shouldSatisfy` elem (DateRange "2024-01-10" "2024-01-10")
            ranges `shouldSatisfy` elem (DateRange "2024-01-08" "2024-01-08")
            M.findWithDefault 0 (Daily Sleep) (syncedCounts result) `shouldSatisfy` (> 0)

        -- Without backfill there is a single incremental call. Because the
        -- refetch window (today-6) reaches back to cover the gap, the whole
        -- window is fetched as one range, not just (today, today).
        it "no backfill fetches only the incremental refetch window" $ do
            calls <- runMem $ do
                forM_ [0..6] $ \i -> do
                    let day = addDaysT' (i - 6) "2024-01-10"
                    when (day /= "2024-01-08") $
                        upsertDailyMetric Sleep day (Just 80) (obj ["day" .= day])
                updateSyncLog (Daily Sleep) "2024-01-09"
                ref <- newIORef []
                _ <- runSync utcZone "2024-01-10" (stubClient ref
                        [obj ["day" .= ("2024-01-10" :: Text), "score" .= (80 :: Int)]] [])
                        Nothing Nothing (Just [Daily Sleep]) 0
                readIORef ref
            callsFor "sleep" calls `shouldBe` [DateRange "2024-01-04" "2024-01-10"]

    describe "sync_sleep_periods" $ do
        it "fetches the whole range in one call and writes the rows" $ do
            (calls, result) <- runMem $ do
                ref <- newIORef []
                res <- runSync utcZone "2024-01-31"
                    (stubClientWithSleep ref [] []
                        [ sleepPeriodRec "a" "2024-01-30"
                        , sleepPeriodRec "b" "2024-01-31" ])
                    Nothing Nothing (Just [SleepPeriodSeries]) 0
                cs <- readIORef ref
                return (cs, res)
            -- Unlike heartrate there is no 30-day window loop.
            callsFor "sleep_periods" calls
                `shouldBe` [DateRange defaultStart "2024-01-31"]
            M.findWithDefault 0 SleepPeriodSeries (syncedCounts result)
                `shouldBe` 2

        it "stores several periods for one day" $ do
            rows <- runMem $ do
                ref <- newIORef []
                _ <- runSync utcZone "2024-01-31"
                    (stubClientWithSleep ref [] []
                        [ sleepPeriodRec "a" "2024-01-31"
                        , sleepPeriodRec "b" "2024-01-31" ])
                    Nothing Nothing (Just [SleepPeriodSeries]) 0
                Db.getSleepPeriods (DateRange "2024-01-31" "2024-01-31")
            length rows `shouldBe` 2

        it "updates the sync log" $ do
            lastDay <- runMem $ do
                ref <- newIORef []
                _ <- runSync utcZone "2024-01-31" (stubClientWithSleep ref [] [] [])
                        Nothing Nothing (Just [SleepPeriodSeries]) 0
                getLastSyncedDay SleepPeriodSeries
            lastDay `shouldBe` Just "2024-01-31"

        it "captures API errors" $ do
            result <- runMem $
                runSync utcZone "2024-01-31" erroringSleepPeriodClient
                    Nothing Nothing (Just [SleepPeriodSeries]) 0
            M.member SleepPeriodSeries (syncErrors result) `shouldBe` True
            M.findWithDefault 0 SleepPeriodSeries (syncedCounts result)
                `shouldBe` 0

        it "backfills the whole window, like heartrate" $ do
            ranges <- runMem $ backfillRanges SleepPeriodSeries 7 "2024-01-10"
            ranges `shouldBe` [DateRange "2024-01-04" "2024-01-10"]

    -- A sync without backfill (the dashboard's button) must still cover the
    -- window the daily sync backfills.
    describe "incremental window" $
        it "reaches back refetchDays even right after a sync" $ do
            range <- runMem $ do
                updateSyncLog (Daily Sleep) "2024-03-10"
                findMissingRange "2024-03-10" (Daily Sleep) "2024-03-10"
            range `shouldBe` Just (DateRange "2024-03-04" "2024-03-10")

    describe "sync_events" $ do
        let syncTags ref tags = runSync utcZone "2024-01-31" (eventClient ref [(Tags, tags)])
                                    Nothing Nothing (Just [EventSeries Tags]) 0
            allTags = Db.getEvents Tags (DateRange defaultStart "2024-01-31")

        it "fetches the whole history in one call and files tags by start_day" $ do
            (calls, rows) <- runMem $ do
                ref <- newIORef []
                _ <- syncTags ref [tagRec "a" "2024-01-30" Nothing]
                (,) <$> readIORef ref <*> Db.getEvents Tags (DateRange "2024-01-30" "2024-01-30")
            callsFor "tags" calls `shouldBe` [DateRange defaultStart "2024-01-31"]
            map (fieldOf "id") rows `shouldBe` [Just (A.String "a")]

        it "drops an event deleted in the app when its day is fetched again" $ do
            rows <- runMem $ do
                ref <- newIORef []
                _ <- syncTags ref [tagRec "a" "2024-01-30" Nothing, tagRec "b" "2024-01-30" Nothing]
                _ <- syncTags ref [tagRec "a" "2024-01-30" Nothing]
                allTags
            map (fieldOf "id") rows `shouldBe` [Just (A.String "a")]

        it "keeps events on days the fetch did not cover" $ do
            rows <- runMem $ do
                ref <- newIORef []
                _ <- syncTags ref [tagRec "old" "2024-01-02" Nothing, tagRec "new" "2024-01-30" Nothing]
                -- The second sync only refetches the last 7 days.
                _ <- syncTags ref [tagRec "new" "2024-01-30" Nothing]
                allTags
            map (fieldOf "id") rows `shouldBe` map (Just . A.String) ["old", "new"]

        it "reads a tag spanning into the range from before it" $ do
            rows <- runMem $ do
                ref <- newIORef []
                _ <- syncTags ref [tagRec "a" "2024-01-20" (Just "2024-01-22")]
                Db.getEvents Tags (DateRange "2024-01-22" "2024-01-31")
            length rows `shouldBe` 1

        it "reads sessions without their 5-second series" $ do
            rows <- runMem $ do
                ref <- newIORef []
                _ <- runSync utcZone "2024-01-31"
                    (eventClient ref [(Sessions, [obj
                        [ "id" .= ("s" :: Text), "day" .= ("2024-01-30" :: Text)
                        , "type" .= ("meditation" :: Text)
                        , "heart_rate" .= obj ["interval" .= (5 :: Int), "items" .= [60 :: Int]] ]])])
                    Nothing Nothing (Just [EventSeries Sessions]) 0
                Db.getEvents Sessions (DateRange "2024-01-30" "2024-01-30")
            map (fieldOf "type") rows `shouldBe` [Just (A.String "meditation")]
            map (fieldOf "heart_rate") rows `shouldBe` [Nothing]

        it "is part of a sync with no metric list" $ do
            calls <- runMem $ do
                ref <- newIORef []
                _ <- runSync utcZone "2024-01-31" (eventClient ref []) Nothing Nothing Nothing 0
                readIORef ref
            map fst calls `shouldBe` ["tags", "workouts", "sessions"]

-- helpers ----------------------------------------------------------------

fieldOf :: Text -> A.Value -> Maybe A.Value
fieldOf k (A.Object o) = KM.lookup (K.fromText k) o
fieldOf _ _            = Nothing

insertHr :: (MonadIO m) => Text -> Int -> DayText -> SqlPersistT m ()
insertHr ts bpm day = rawExecute
    "INSERT INTO heartrate (timestamp, bpm, day) VALUES (?, ?, ?)"
    [toPersistValue ts, toPersistValue bpm, toPersistValue day]

-- | Add an Int day offset to a day.
addDaysT' :: Int -> DayText -> DayText
addDaysT' n = addDaysT (fromIntegral n)

-- | Day difference end - start (as Integer) for the 30-day window assertion.
diffDaysT :: DayText -> DayText -> Integer
diffDaysT end start = diffDays (parseDay end) (parseDay start)
