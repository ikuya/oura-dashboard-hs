{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE FlexibleContexts  #-}

-- | Database layer tests, run against an in-memory SQLite database with the
-- Persistent schema applied.
module DbSpec (spec) where

import ClassyPrelude
import Test.Hspec
import Database.Persist.Sqlite (runSqlite, runMigrationSilent)
import Database.Persist.Sql    (Single (..), SqlPersistT, rawExecute, rawSql,
                                toPersistValue)
import qualified Data.Aeson as A
import Data.Aeson ((.=))
import qualified Data.Aeson.Key as K
import qualified Data.Aeson.KeyMap as KM
import qualified Data.Map.Strict as M

import DateText
import Metric
import Model (migrateAll)
import Db
import Zones (newYork, tokyo, utcZone)

-- | Run a DB action against a fresh in-memory database with the schema
-- migrated. Each call gets an isolated database.
-- Signature left to inference to avoid importing the ResourceT/NoLoggingT
-- stack that runSqlite fixes internally.
runMem action = runSqlite ":memory:" $ do
    _ <- runMigrationSilent migrateAll
    action

-- | Extract a field from an aeson Value (Object) for assertions.
field :: Text -> A.Value -> Maybe A.Value
field k (A.Object o) = KM.lookup (K.fromText k) o
field _ _            = Nothing

spec :: Spec
spec = do
    describe "groupInOrder" $ do
        it "keeps each key's values in input order" $
            groupInOrder [(1 :: Int, 'a'), (2, 'x'), (1, 'b'), (2, 'y'), (1, 'c')]
                `shouldBe` M.fromList [(1, "abc"), (2, "xy")]

    describe "upsert_daily_metric / get_daily_metrics" $ do
        it "upserts and gets a daily metric" $ do
            rows <- runMem $ do
                upsertDailyMetric Sleep "2024-01-01" (Just 85)
                    (A.object ["score" .= (85 :: Int), "day" .= ("2024-01-01" :: Text)])
                getDailyMetrics Sleep (DateRange "2024-01-01" "2024-01-01")
            length rows `shouldBe` 1
            field "day" (headEx rows) `shouldBe` Just (A.String "2024-01-01")
            field "score" (headEx rows) `shouldBe` Just (A.Number 85)

        it "replaces an existing record" $ do
            rows <- runMem $ do
                upsertDailyMetric Sleep "2024-01-01" (Just 70) (A.object ["score" .= (70 :: Int)])
                upsertDailyMetric Sleep "2024-01-01" (Just 90) (A.object ["score" .= (90 :: Int)])
                getDailyMetrics Sleep (DateRange "2024-01-01" "2024-01-01")
            length rows `shouldBe` 1
            field "score" (headEx rows) `shouldBe` Just (A.Number 90)

        it "respects the date range" $ do
            rows <- runMem $ do
                forM_ [("2024-01-01", 70), ("2024-01-05", 80), ("2024-01-10", 90)] $ \(d, s) ->
                    upsertDailyMetric Sleep d (Just s) (A.object ["score" .= s])
                getDailyMetrics Sleep (DateRange "2024-01-03" "2024-01-07")
            length rows `shouldBe` 1
            field "day" (headEx rows) `shouldBe` Just (A.String "2024-01-05")

        it "returns rows sorted by day" $ do
            rows <- runMem $ do
                forM_ ["2024-01-03", "2024-01-01", "2024-01-02"] $ \d ->
                    upsertDailyMetric Readiness d (Just 75) (A.object ["score" .= (75 :: Int)])
                getDailyMetrics Readiness (DateRange "2024-01-01" "2024-01-03")
            let days = mapMaybe (field "day") rows
            days `shouldBe` [A.String "2024-01-01", A.String "2024-01-02", A.String "2024-01-03"]

        it "merges json fields" $ do
            rows <- runMem $ do
                upsertDailyMetric Sleep "2024-01-01" (Just 80)
                    (A.object ["score" .= (80 :: Int), "contributors" .= A.object ["deep_sleep" .= (90 :: Int)]])
                getDailyMetrics Sleep (DateRange "2024-01-01" "2024-01-01")
            field "contributors" (headEx rows)
                `shouldBe` Just (A.object ["deep_sleep" .= (90 :: Int)])

    describe "get_daily_metrics_bulk" $ do
        it "returns rows keyed by metric" $ do
            result <- runMem $ do
                upsertDailyMetric Sleep "2024-01-01" (Just 80) (A.object ["score" .= (80 :: Int)])
                upsertDailyMetric Readiness "2024-01-01" (Just 70) (A.object ["score" .= (70 :: Int)])
                getDailyMetricsBulk [Sleep, Readiness, Activity] (DateRange "2024-01-01" "2024-01-01")
            (field "score" =<< headMay (M.findWithDefault [] Sleep result))
                `shouldBe` Just (A.Number 80)
            (field "score" =<< headMay (M.findWithDefault [] Readiness result))
                `shouldBe` Just (A.Number 70)
            M.lookup Activity result `shouldBe` Just []

        it "returns empty map for empty metrics" $ do
            result <- runMem $ getDailyMetricsBulk [] (DateRange "2024-01-01" "2024-01-31")
            result `shouldBe` M.empty

    describe "upsert_heartrate_batch / get_heartrate" $ do
        it "inserts records" $ do
            (count, rows) <- runMem $ do
                c <- upsertHeartrateBatch utcZone
                    [("2024-01-01T00:00:00", Just 60), ("2024-01-01T00:01:00", Just 62)]
                rs <- getHeartrate (DateRange "2024-01-01" "2024-01-01")
                return (c, rs)
            count `shouldBe` 2
            length rows `shouldBe` 2

        it "ignores duplicate timestamps" $ do
            rows <- runMem $ do
                _ <- upsertHeartrateBatch utcZone [("2024-01-01T00:00:00", Just 60)]
                _ <- upsertHeartrateBatch utcZone [("2024-01-01T00:00:00", Just 60)]
                getHeartrate (DateRange "2024-01-01" "2024-01-01")
            length rows `shouldBe` 1

        it "skips invalid records" $ do
            count <- runMem $ upsertHeartrateBatch utcZone
                [("", Just 60), ("2024-01-01T01:00:00", Nothing), ("2024-01-01T02:00:00", Just 65)]
            count `shouldBe` 1

        it "respects the date range" $ do
            rows <- runMem $ do
                _ <- upsertHeartrateBatch utcZone
                    [ ("2024-01-01T12:00:00", Just 60)
                    , ("2024-01-05T12:00:00", Just 65)
                    , ("2024-01-10T12:00:00", Just 70) ]
                getHeartrate (DateRange "2024-01-03" "2024-01-07")
            length rows `shouldBe` 1
            field "bpm" (headEx rows) `shouldBe` Just (A.Number 65)

    describe "heart rate days in a zone" $ do
        it "files a sample under its day in the zone" $ do
            (day13, day14) <- runMem $ do
                _ <- upsertHeartrateBatch tokyo
                    [ ("2024-01-13T14:59:00.000Z", Just 60)  -- 23:59 JST
                    , ("2024-01-13T15:00:00.000Z", Just 62) ] -- 00:00 JST
                (,) <$> getHeartrate (DateRange "2024-01-13" "2024-01-13")
                    <*> getHeartrate (DateRange "2024-01-14" "2024-01-14")
            map (field "bpm") day13 `shouldBe` [Just (A.Number 60)]
            map (field "bpm") day14 `shouldBe` [Just (A.Number 62)]

        it "re-files rows filed by their UTC date" $ do
            (refiled, days) <- runMem $ do
                -- How rows were filed before the zone setting.
                _ <- upsertHeartrateBatch utcZone
                    [ ("2024-01-13T14:59:00.000Z", Just 60)
                    , ("2024-01-13T15:00:00.000Z", Just 62) ]
                n <- retagHeartrateDays tokyo
                (,) n <$> heartrateDays
            refiled `shouldBe` Just 1
            days `shouldBe` [ ("2024-01-13T14:59:00.000Z", "2024-01-13")
                            , ("2024-01-13T15:00:00.000Z", "2024-01-14") ]

        it "does nothing once the rows are filed in the zone" $ do
            again <- runMem $ do
                _ <- retagHeartrateDays tokyo
                _ <- upsertHeartrateBatch tokyo [("2024-01-13T15:00:00.000Z", Just 62)]
                retagHeartrateDays tokyo
            again `shouldBe` Nothing

        it "re-files across daylight saving time when the zone changes" $ do
            days <- runMem $ do
                _ <- retagHeartrateDays tokyo
                _ <- upsertHeartrateBatch tokyo
                    [ ("2024-03-10T04:30:00.000Z", Just 60)  -- 23:30 EST, 3/9
                    , ("2024-03-10T08:30:00.000Z", Just 61)  -- 04:30 EDT, 3/10
                    , ("2024-07-01T03:30:00.000Z", Just 62)  -- 23:30 EDT, 6/30
                    , ("2024-11-03T04:30:00.000Z", Just 63)  -- 00:30 EDT, 11/3
                    , ("2024-11-04T04:30:00.000Z", Just 64) ] -- 23:30 EST, 11/3
                _ <- retagHeartrateDays newYork
                heartrateDays
            map snd days `shouldBe`
                ["2024-03-09", "2024-03-10", "2024-06-30", "2024-11-03", "2024-11-03"]

    describe "sync_log" $ do
        it "updates and gets last synced day" $ do
            d <- runMem $ do
                updateSyncLog (Daily Sleep) "2024-01-15"
                getLastSyncedDay (Daily Sleep)
            d `shouldBe` Just "2024-01-15"

        it "returns Nothing when not synced" $ do
            d <- runMem $ getLastSyncedDay (Daily Sleep)
            d `shouldBe` Nothing

        it "replaces old value" $ do
            d <- runMem $ do
                updateSyncLog (Daily Sleep) "2024-01-10"
                updateSyncLog (Daily Sleep) "2024-01-20"
                getLastSyncedDay (Daily Sleep)
            d `shouldBe` Just "2024-01-20"

    describe "advice_history" $ do
        it "saves and gets advice by saved_at date" $ do
            entry <- runMem $ do
                _ <- saveAdvice "2024-01-01" "2024-01-14" "健康状態は良好です。"
                -- saved_at uses today's date; fetch dates then look up.
                dates <- getAdviceDates utcZone
                case dates of
                    (d : _) -> case field "day" d of
                        Just (A.String day) -> getAdviceForDate utcZone (DayText day)
                        _ -> return []
                    _ -> return []
            map savedAdviceContent entry `shouldBe` ["健康状態は良好です。"]
            map savedAdvicePeriod entry `shouldBe` [DateRange "2024-01-01" "2024-01-14"]

        it "finds an advice by the saved_at saveAdvice returns" $ do
            entry <- runMem $ getAdviceAt =<< saveAdvice "2024-01-01" "2024-01-14" "advice A"
            savedAdviceContent <$> entry `shouldBe` Just "advice A"

        it "keeps the follow-ups of each advice apart, oldest first" $ do
            (a, b) <- runMem $ do
                insertAdviceRaw "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "advice A"
                _ <- saveFollowup "2024-01-14T10:00:00+00:00" "q1" "a1"
                _ <- saveFollowup "2024-01-20T10:00:00+00:00" "other" "x"
                _ <- saveFollowup "2024-01-14T10:00:00+00:00" "q2" "a2"
                (,) <$> getFollowups "2024-01-14T10:00:00+00:00" <*> getFollowups "2024-01-15T10:00:00+00:00"
            map (followupQuestion &&& followupAnswer) a `shouldBe` [("q1", "a1"), ("q2", "a2")]
            b `shouldBe` []

        it "returns nothing when missing" $ do
            entry <- runMem $ getAdviceForDate utcZone "2024-01-01"
            entry `shouldBe` []

        it "keeps every advice saved on a day, oldest first" $ do
            entries <- runMem $ do
                insertAdviceRaw "2024-01-14T12:00:00+00:00" "2024-01-01" "2024-01-14" "advice B"
                insertAdviceRaw "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "advice A"
                insertAdviceRaw "2024-01-15T10:00:00+00:00" "2024-01-02" "2024-01-15" "advice C"
                getAdviceForDate utcZone "2024-01-14"
            map savedAdviceContent entries `shouldBe` ["advice A", "advice B"]

        it "groups dates by day" $ do
            dates <- runMem $ do
                insertAdviceRaw "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "advice A"
                insertAdviceRaw "2024-01-14T12:00:00+00:00" "2024-01-01" "2024-01-14" "advice B"
                insertAdviceRaw "2024-01-20T10:00:00+00:00" "2024-01-07" "2024-01-20" "advice C"
                getAdviceDates utcZone
            length dates `shouldBe` 2
            (field "day" =<< headMay dates) `shouldBe` Just (A.String "2024-01-14")
            (field "day" =<< headMay (drop 1 dates)) `shouldBe` Just (A.String "2024-01-20")

        it "counts a day in the zone" $ do
            (dates, entries) <- runMem $ do
                insertAdviceRaw "2024-01-13T14:00:00.000000+00:00" "2024-01-01" "2024-01-13" "23:00 JST"
                insertAdviceRaw "2024-01-13T16:00:00.000000+00:00" "2024-01-01" "2024-01-14" "01:00 JST"
                insertAdviceRaw "2024-01-14T14:00:00.000000+00:00" "2024-01-01" "2024-01-14" "23:00 JST, a day on"
                (,) <$> getAdviceDates tokyo <*> getAdviceForDate tokyo "2024-01-14"
            mapMaybe (field "day") dates `shouldBe` [A.String "2024-01-13", A.String "2024-01-14"]
            mapMaybe (field "saved_at") dates `shouldBe`
                [ A.String "2024-01-13T14:00:00.000000+00:00"
                , A.String "2024-01-14T14:00:00.000000+00:00" ]
            map savedAdviceContent entries `shouldBe` ["01:00 JST", "23:00 JST, a day on"]

        it "finds the latest advice saved before a time" $ do
            (before, between, first) <- runMem $ do
                insertAdviceRaw "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "advice A"
                insertAdviceRaw "2024-01-20T10:00:00+00:00" "2024-01-07" "2024-01-20" "advice B"
                (,,) <$> getAdviceBefore "2024-01-21T00:00:00+00:00"
                     <*> getAdviceBefore "2024-01-20T10:00:00+00:00"
                     <*> getAdviceBefore "2024-01-14T10:00:00+00:00"
            savedAdviceContent <$> before `shouldBe` Just "advice B"
            savedAdvicePeriod <$> before `shouldBe` Just (DateRange "2024-01-07" "2024-01-20")
            savedAdviceContent <$> between `shouldBe` Just "advice A"
            first `shouldBe` Nothing

    describe "get_score_averages" $ do
        it "averages each metric's scored days in the range" $ do
            avgs <- runMem $ do
                upsertDailyMetric Sleep "2024-01-01" (Just 70) (A.object [])
                upsertDailyMetric Sleep "2024-01-02" (Just 80) (A.object [])
                upsertDailyMetric Sleep "2024-01-03" Nothing (A.object [])
                upsertDailyMetric Sleep "2024-01-04" (Just 10) (A.object [])
                upsertDailyMetric Activity "2024-01-02" Nothing (A.object [])
                getScoreAverages [Sleep, Readiness, Activity] (DateRange "2024-01-01" "2024-01-03")
            avgs `shouldBe` M.fromList [(Sleep, 75)]

    describe "get_monthly_means" $ do
        let month m mean days = A.object ["month" .= (m :: Text), "mean" .= (mean :: Double), "days" .= (days :: Int)]

        it "averages each series by calendar month, skipping days without a value" $ do
            means <- runMem $ do
                upsertDailyMetric Readiness "2024-01-30" (Just 70) (A.object [])
                upsertDailyMetric Readiness "2024-01-31" (Just 80) (A.object [])
                upsertDailyMetric Readiness "2024-02-01" (Just 60) (A.object [])
                upsertDailyMetric Readiness "2024-02-02" Nothing (A.object [])
                upsertDailyMetric Activity "2024-01-31" (Just 90) (A.object ["steps" .= (8000 :: Int)])
                upsertDailyMetric Activity "2024-02-01" (Just 50) (A.object [])
                getMonthlyMeans
            M.lookup "readiness" means `shouldBe` Just [month "2024-01" 75 2, month "2024-02" 60 1]
            M.lookup "activity" means `shouldBe` Just [month "2024-01" 90 1, month "2024-02" 50 1]
            M.lookup "steps" means `shouldBe` Just [month "2024-01" 8000 1]
            M.lookup "sleep" means `shouldBe` Just []

        it "reads the night vitals off each day's main sleep period" $ do
            let hrv v p = p `withField` ("average_hrv", A.Number v)
            means <- runMem $ do
                _ <- upsertSleepPeriods
                    [ hrv 40 (sleepPeriod "a" "2024-01-01" "2023-12-31T23:30:00+09:00" "long_sleep")
                    , hrv 99 (sleepPeriod "b" "2024-01-01" "2024-01-01T14:00:00+09:00" "sleep")
                    , hrv 60 (sleepPeriod "c" "2024-01-02" "2024-01-01T23:30:00+09:00" "long_sleep")
                    , hrv 99 (sleepPeriod "d" "2024-01-03" "2024-01-03T19:00:00+09:00" "late_nap") ]
                getMonthlyMeans
            M.lookup "average_hrv" means `shouldBe` Just [month "2024-01" 50 2]
            M.lookup "lowest_heart_rate" means `shouldBe` Just []

    describe "upsert_sleep_periods / get_sleep_periods" $ do
        it "inserts records" $ do
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ sleepPeriod "a" "2024-01-01" "2023-12-31T23:30:00+09:00" "long_sleep"
                    , sleepPeriod "b" "2024-01-01" "2024-01-01T14:00:00+09:00" "sleep" ]
                getSleepPeriods (DateRange "2024-01-01" "2024-01-01")
            map (field "id") rows `shouldBe` [Just (A.String "a"), Just (A.String "b")]

        it "replaces a record with the same id" $ do
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ sleepPeriod "a" "2024-01-01" "2023-12-31T23:30:00+09:00" "long_sleep" ]
                _ <- upsertSleepPeriods
                    [ (sleepPeriod "a" "2024-01-01" "2023-12-31T23:30:00+09:00" "long_sleep")
                        `withField` ("time_in_bed", A.Number 999) ]
                getSleepPeriods (DateRange "2024-01-01" "2024-01-01")
            length rows `shouldBe` 1
            field "time_in_bed" (headEx rows) `shouldBe` Just (A.Number 999)

        it "skips records without an id or day" $ do
            n <- runMem $ upsertSleepPeriods
                [ sleepPeriod "a" "2024-01-01" "2023-12-31T23:30:00+09:00" "long_sleep"
                , A.object ["day" .= ("2024-01-01" :: Text)]      -- no id
                , A.object ["id" .= ("c" :: Text)]                -- no day
                ]
            n `shouldBe` 1

        it "hides deleted and rest periods" $ do
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ sleepPeriod "a" "2024-01-01" "2024-01-01T01:00:00+09:00" "long_sleep"
                    , sleepPeriod "b" "2024-01-01" "2024-01-01T02:00:00+09:00" "rest"
                    , sleepPeriod "c" "2024-01-01" "2024-01-01T03:00:00+09:00" "deleted"
                    , sleepPeriod "d" "2024-01-01" "2024-01-01T04:00:00+09:00" "late_nap" ]
                getSleepPeriods (DateRange "2024-01-01" "2024-01-01")
            map (field "id") rows `shouldBe` [Just (A.String "a"), Just (A.String "d")]

        it "hides the short periods the Oura app does not count" $ do
            let unscored p = p `withField` ("sleep_score_delta", A.Null)
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ unscored (sleepPeriod "a" "2024-01-01" "2024-01-01T01:00:00+09:00" "long_sleep")
                    , unscored (sleepPeriod "b" "2024-01-01" "2024-01-01T14:00:00+09:00" "sleep")
                    , unscored (sleepPeriod "c" "2024-01-01" "2024-01-01T19:00:00+09:00" "late_nap")
                    , (sleepPeriod "d" "2024-01-01" "2024-01-01T16:00:00+09:00" "sleep")
                        `withField` ("sleep_score_delta", A.Number 0) ]
                getSleepPeriods (DateRange "2024-01-01" "2024-01-01")
            map (field "id") rows `shouldBe` [Just (A.String "a"), Just (A.String "d")]

        it "orders by bedtime_start, not by insertion" $ do
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ sleepPeriod "late" "2024-01-01" "2024-01-01T14:00:00+09:00" "sleep"
                    , sleepPeriod "early" "2024-01-01" "2023-12-31T23:30:00+09:00" "long_sleep" ]
                getSleepPeriods (DateRange "2024-01-01" "2024-01-01")
            map (field "id") rows
                `shouldBe` [Just (A.String "early"), Just (A.String "late")]

        it "respects the date range" $ do
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ sleepPeriod "a" "2024-01-01" "2024-01-01T01:00:00+09:00" "long_sleep"
                    , sleepPeriod "b" "2024-01-05" "2024-01-05T01:00:00+09:00" "long_sleep"
                    , sleepPeriod "c" "2024-01-10" "2024-01-10T01:00:00+09:00" "long_sleep" ]
                getSleepPeriods (DateRange "2024-01-02" "2024-01-09")
            map (field "id") rows `shouldBe` [Just (A.String "b")]

        it "drops the fields the charts never read" $ do
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ (sleepPeriod "a" "2024-01-01" "2024-01-01T01:00:00+09:00" "long_sleep")
                        `withField` ("sleep_phase_30_sec", A.String "4444")
                        `withField` ("movement_30_sec", A.String "1111") ]
                getSleepPeriods (DateRange "2024-01-01" "2024-01-01")
            field "sleep_phase_5_min" (headEx rows) `shouldBe` Just (A.String "4123")
            field "sleep_phase_30_sec" (headEx rows) `shouldBe` Nothing
            field "movement_30_sec" (headEx rows) `shouldBe` Nothing

        it "keeps the nightly vitals and their 5-minute series" $ do
            let series = A.object ["interval" .= (300 :: Int), "items" .= [A.Null, A.Number 42]]
            rows <- runMem $ do
                _ <- upsertSleepPeriods
                    [ (sleepPeriod "a" "2024-01-01" "2024-01-01T01:00:00+09:00" "long_sleep")
                        `withField` ("average_hrv", A.Number 43)
                        `withField` ("lowest_heart_rate", A.Number 52)
                        `withField` ("hrv", series) ]
                getSleepPeriods (DateRange "2024-01-01" "2024-01-01")
            field "average_hrv" (headEx rows) `shouldBe` Just (A.Number 43)
            field "lowest_heart_rate" (headEx rows) `shouldBe` Just (A.Number 52)
            field "hrv" (headEx rows) `shouldBe` Just series

    describe "get_sync_status" $ do
        it "reports all metrics" $ do
            status <- runMem getSyncStatus
            case status of
                A.Object o ->
                    sort (KM.keys o) `shouldBe` sort
                        [ "sleep", "readiness", "activity", "stress", "spo2"
                        , "resilience", "cardiovascular_age", "vo2_max", "sleep_time"
                        , "temperature", "heartrate", "sleep_periods"
                        , "tags", "workouts", "sessions" ]
                _ -> expectationFailure "status is not an object"

        it "counts rows" $ do
            status <- runMem $ do
                upsertDailyMetric Sleep "2024-01-01" (Just 80) (A.object ["score" .= (80 :: Int)])
                upsertDailyMetric Sleep "2024-01-02" (Just 85) (A.object ["score" .= (85 :: Int)])
                updateSyncLog (Daily Sleep) "2024-01-02"
                getSyncStatus
            let sleepRows = field "sleep" status >>= field "rows"
                sleepLast = field "sleep" status >>= field "last_day"
            sleepRows `shouldBe` Just (A.Number 2)
            sleepLast `shouldBe` Just (A.String "2024-01-02")

-- | A sleep period record shaped like the Oura response, with the fields the
-- API projects populated.
sleepPeriod :: Text -> Text -> Text -> Text -> A.Value
sleepPeriod ouraId day bedtimeStart sleepType = A.object
    [ "id" .= ouraId
    , "day" .= day
    , "type" .= sleepType
    , "period" .= (1 :: Int)
    , "bedtime_start" .= bedtimeStart
    , "bedtime_end" .= bedtimeStart
    , "sleep_phase_5_min" .= ("4123" :: Text)
    , "deep_sleep_duration" .= (300 :: Int)
    , "light_sleep_duration" .= (300 :: Int)
    , "rem_sleep_duration" .= (300 :: Int)
    , "awake_time" .= (300 :: Int)
    , "total_sleep_duration" .= (900 :: Int)
    , "time_in_bed" .= (1200 :: Int)
    , "sleep_score_delta" .= (1 :: Int)
    ]

-- | Add or override one field of a record.
withField :: A.Value -> (Text, A.Value) -> A.Value
withField (A.Object o) (k, v) = A.Object (KM.insert (K.fromText k) v o)
withField other _             = other

-- | Insert an advice_history row with an explicit saved_at (for grouping tests).
insertAdviceRaw
    :: (MonadIO m)
    => Text -> Text -> Text -> Text -> SqlPersistT m ()
insertAdviceRaw savedAt ps pe content =
    rawExecute
        "INSERT INTO advice_history (saved_at, period_start, period_end, content) VALUES (?, ?, ?, ?)"
        [ toPersistValue savedAt, toPersistValue ps
        , toPersistValue pe, toPersistValue content ]

-- | Every heart rate row's timestamp and the day it is filed under.
heartrateDays :: (MonadIO m) => SqlPersistT m [(Text, Text)]
heartrateDays = do
    rows <- rawSql "SELECT timestamp, day FROM heartrate ORDER BY timestamp" []
    return [ (ts, day) | (Single ts, Single day) <- rows ]
