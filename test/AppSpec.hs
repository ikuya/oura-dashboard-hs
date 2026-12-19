{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | API tests: auth, metrics, heartrate, sync and advice.
module AppSpec (spec) where

import TestImport
import qualified Data.Aeson as A
import Data.Aeson ((.=))
import qualified Data.Map.Strict as M
import Database.Persist.Sql (rawExecute, toPersistValue)
import Advice (AdviceError (..), AdviceJob (..), JobStatus (..))
import DateText (DateRange (..))
import qualified Db
import Metric (EventKind (..))

-- | A stub Oura client returning fixed sleep records; used by the sync test.
syncStubClient :: OuraClient
syncStubClient = OuraClient
    { getDailySleep = \_ -> return
        [ A.object ["day" .= ("2024-01-10" :: Text), "score" .= (80 :: Int)] ]
    , getDailyReadiness = e, getDailyActivity = e, getDailyStress = e
    , getDailySpo2 = e, getDailyResilience = e, getDailyCardiovascularAge = e
    , getVO2Max = e, getHeartrate = e, getSleepPeriods = e, getEvents = const e }
  where e _ = return []

spec :: Spec
spec = do
    describe "auth" $ withApp $ do
        it "login page is served without naming the app" $ do
            get LoginR
            statusIs 200
            bodyContains "Sign in"
            bodyNotContains "Oura"

        it "login succeeds with correct password and redirects home" $ do
            login
            statusIs 303
            redirectsTo HomeR
            get MetricsR
            statusIs 200

        it "login fails with wrong password" $ do
            postPassword "wrong"
            statusIs 401
            bodyContains "Invalid password"
            get MetricsR
            statusIs 401

        it "login without a CSRF token is rejected" $ do
            request $ do
                setMethod "POST"
                setUrl LoginR
                addPostParam "password" "test-password"
            statusIs 403

        it "too many failures lock the IP out, even with the right password" $ do
            replicateM_ 5 (postPassword "wrong")
            postPassword "test-password"
            statusIs 429
            get MetricsR
            statusIs 401

        it "login page redirects home once logged in" $ do
            login
            get LoginR
            statusIs 303
            redirectsTo HomeR

        it "logout then protected endpoint returns 401" $ do
            login
            get LoginR  -- any page refreshes the XSRF-TOKEN cookie
            request $ setMethod "POST" >> setUrl LogoutR >> addTokenFromCookie
            statusIs 303
            redirectsTo LoginR
            get MetricsR
            statusIs 401

        it "protected endpoint requires auth" $ do
            get MetricsR
            statusIs 401

        it "API POST without the CSRF header is rejected" $ do
            login
            request $ setMethod "POST" >> setUrl SyncR
            statusIs 403

    describe "caching" $ withApp $ do
        -- The frontend is ES modules at fixed URLs; a long max-age would keep
        -- the browser on old modules after a deploy.
        it "static files must be revalidated" $ do
            login
            get ("/static/charts.js" :: Text)
            statusIs 200
            assertHeader "Cache-Control" "no-cache"

        it "the dashboard page must be revalidated" $ do
            login
            get HomeR
            statusIs 200
            assertHeader "Cache-Control" "no-cache"

    describe "metrics" $ withApp $ do
        it "empty metrics returns 200 object" $ do
            login
            request $ setMethod "GET" >> setUrl MetricsR
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200

        it "metrics with data returns the row" $ do
            login
            insertMetric "sleep" "2024-01-10" (Just 80) "{\"score\":80}"
            request $ setMethod "GET" >> setUrl MetricsR
                >> addGetParam "metric" "sleep"
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"score\":80"

        it "ignores unknown metric" $ do
            login
            request $ setMethod "GET" >> setUrl MetricsR
                >> addGetParam "metric" "sleep,unknown_metric"
            statusIs 200
            bodyContains "sleep"
            bodyNotContains "unknown_metric"

        it "single metric valid" $ do
            login
            insertMetric "readiness" "2024-01-05" (Just 75) "{\"score\":75}"
            request $ setMethod "GET" >> setUrl (MetricR "readiness")
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"score\":75"

        it "single metric unknown returns 400" $ do
            login
            get (MetricR "unknown")
            statusIs 400

        it "fields keeps day, score and the named fields only" $ do
            login
            insertMetric "activity" "2024-01-10" (Just 84)
                "{\"steps\":8000,\"class_5_min\":\"1122\",\"met\":{\"interval\":60}}"
            request $ setMethod "GET" >> setUrl (MetricR "activity")
                >> addGetParam "fields" "steps"
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"day\":\"2024-01-10\""
            bodyContains "\"score\":84"
            bodyContains "\"steps\":8000"
            bodyNotContains "class_5_min"
            bodyNotContains "interval"

        it "fields tolerates spaces and empty items" $ do
            login
            insertMetric "activity" "2024-01-10" (Just 84)
                "{\"steps\":8000,\"class_5_min\":\"1122\"}"
            request $ setMethod "GET" >> setUrl (MetricR "activity")
                >> addGetParam "fields" " steps , ,"
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"steps\":8000"
            bodyNotContains "class_5_min"

        it "an empty fields value leaves day and score only" $ do
            login
            insertMetric "activity" "2024-01-10" (Just 84) "{\"steps\":8000}"
            request $ setMethod "GET" >> setUrl (MetricR "activity")
                >> addGetParam "fields" ""
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"score\":84"
            bodyNotContains "steps"

        it "without fields the whole row is returned" $ do
            login
            insertMetric "activity" "2024-01-10" (Just 84)
                "{\"steps\":8000,\"class_5_min\":\"1122\"}"
            request $ setMethod "GET" >> setUrl (MetricR "activity")
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "class_5_min"

        it "an invalid date query param returns 400" $ do
            login
            request $ setMethod "GET" >> setUrl MetricsR
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-02-31"
            statusIs 400

    describe "monthly" $ withApp $ do
        -- The means are cached under the sync_log stamps, so a row written
        -- without a sync (as only a test does) stays hidden until one runs.
        it "reuses the means until a sync is logged" $ do
            login
            insertMetric "sleep" "2024-01-10" (Just 80) "{}"
            insertSyncLog "sleep" "2024-01-10T00:00:00+00:00"
            get MonthlyR
            statusIs 200
            bodyContains "\"mean\":80"
            insertMetric "sleep" "2024-01-11" (Just 60) "{}"
            get MonthlyR
            bodyContains "\"mean\":80"
            insertSyncLog "sleep" "2024-01-11T00:00:00+00:00"
            get MonthlyR
            bodyContains "\"mean\":70"

    describe "heartrate" $ withApp $ do
        it "returns heartrate rows" $ do
            login
            insertHr "2024-01-10T12:00:00" 65 "2024-01-10"
            request $ setMethod "GET" >> setUrl HeartrateR
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"bpm\":65"

    describe "sleep periods" $ withApp $ do
        it "returns periods in the range" $ do
            login
            insertSleepPeriod "a" "2024-01-10" "2024-01-09T23:30:00+09:00" "long_sleep"
            request $ setMethod "GET" >> setUrl SleepPeriodsR
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"sleep_phase_5_min\":\"4123\""

        it "excludes periods outside the range" $ do
            login
            insertSleepPeriod "a" "2024-02-10" "2024-02-09T23:30:00+09:00" "long_sleep"
            request $ setMethod "GET" >> setUrl SleepPeriodsR
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "[]"

        it "excludes rest periods" $ do
            login
            insertSleepPeriod "a" "2024-01-10" "2024-01-10T14:00:00+09:00" "rest"
            request $ setMethod "GET" >> setUrl SleepPeriodsR
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "[]"

        it "requires auth" $ do
            get SleepPeriodsR
            statusIs 401

    describe "events" $ withApp $ do
        it "returns each kind touching the range" $ do
            login
            runDB $ void $ Db.replaceEvents Tags (DateRange "2024-01-01" "2024-01-31")
                [ A.object [ "id" .= ("t" :: Text), "start_day" .= ("2024-01-10" :: Text)
                           , "tag_type_code" .= ("tag_sleep_alcohol" :: Text) ] ]
            request $ setMethod "GET" >> setUrl EventsR
                >> addGetParam "start" "2024-01-01" >> addGetParam "end" "2024-01-31"
            statusIs 200
            bodyContains "\"tag_type_code\":\"tag_sleep_alcohol\""
            bodyContains "\"workouts\":[]"
            bodyContains "\"sessions\":[]"

        it "requires auth" $ do
            get EventsR
            statusIs 401

    describe "sync status" $ withApp $ do
        it "reports sleep and heartrate" $ do
            login
            get SyncStatusR
            statusIs 200
            bodyContains "sleep"
            bodyContains "heartrate"

    describe "sync (stub client)" $ withAppClient (Just syncStubClient) $ do
        it "trigger sync returns 202 with synced counts" $ do
            login
            request $ do
                setMethod "POST"
                setUrl SyncR
                addTokenFromCookie
                setRequestBody "{\"start\":\"2024-01-01\",\"end\":\"2024-01-31\",\"metrics\":[\"sleep\"]}"
                addRequestHeader ("Content-Type", "application/json")
            statusIs 202
            bodyContains "synced"

        it "sync with malformed JSON body uses defaults and returns 202" $ do
            login
            request $ do
                setMethod "POST"
                setUrl SyncR
                addTokenFromCookie
                setRequestBody "{ not json"
                addRequestHeader ("Content-Type", "application/json")
            statusIs 202
            bodyContains "synced"

        it "sync with no body uses defaults and returns 202" $ do
            login
            request $ setMethod "POST" >> setUrl SyncR >> addTokenFromCookie
            statusIs 202
            bodyContains "synced"

        -- An impossible "end" used to reach the heartrate window arithmetic,
        -- where parseDay called error and the request died as a 500.
        it "sync with an impossible end date returns 400" $ do
            login
            request $ do
                setMethod "POST"
                setUrl SyncR
                addTokenFromCookie
                setRequestBody "{\"end\":\"1999-13-45\",\"metrics\":[\"heartrate\"]}"
                addRequestHeader ("Content-Type", "application/json")
            statusIs 400

        it "sync with a malformed start date returns 400" $ do
            login
            request $ do
                setMethod "POST"
                setUrl SyncR
                addTokenFromCookie
                setRequestBody "{\"start\":\"not-a-date\"}"
                addRequestHeader ("Content-Type", "application/json")
            statusIs 400

    describe "advice" $ withApp $ do
        it "POST /api/advice with no data returns 400" $ do
            login
            request $ setMethod "POST" >> setUrl AdviceR >> addTokenFromCookie
            statusIs 400
            bodyContains "\"error_code\":\"no_data\""

        it "job not found returns 404" $ do
            login
            get (AdviceJobR "unknown-job")
            statusIs 404

        it "completed job returns 200 with advice" $ do
            login
            insertJob "job-done" Completed "健康状態は良好です。" Nothing
            get (AdviceJobR "job-done")
            statusIs 200
            bodyContains "健康状態は良好です。"

        it "failed job returns 502" $ do
            login
            insertJob "job-failed" Failed "" (Just AdviceTimeout)
            get (AdviceJobR "job-failed")
            statusIs 502
            bodyContains "\"error_code\":\"timeout\""

        it "history list returns saved advice" $ do
            login
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "some advice"
            get AdviceHistoryR
            statusIs 200
            bodyContains "2024-01-14"

        it "history entry valid returns advice" $ do
            login
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "テストアドバイス"
            get (AdviceEntryR "2024-01-14")
            statusIs 200
            bodyContains "テストアドバイス"

        it "history entry compares with the advice before it" $ do
            login
            insertMetric "sleep" "2024-01-05" (Just 70) "{}"
            insertMetric "sleep" "2024-01-12" (Just 80) "{}"
            insertAdvice "2024-01-08T10:00:00+00:00" "2023-12-26" "2024-01-08" "前のアドバイス"
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "テストアドバイス"
            get (AdviceEntryR "2024-01-14")
            statusIs 200
            bodyContains "\"saved_at\":\"2024-01-08T10:00:00+00:00\""
            bodyContains "{\"average\":75,\"metric\":\"sleep\",\"previous\":70}"

        it "history entry defaults to the day's latest advice" $ do
            login
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "朝のアドバイス"
            insertAdvice "2024-01-14T12:00:00+00:00" "2024-01-01" "2024-01-14" "昼のアドバイス"
            get (AdviceEntryR "2024-01-14")
            statusIs 200
            bodyContains "昼のアドバイス"
            bodyContains "\"saved_ats\":[\"2024-01-14T10:00:00+00:00\",\"2024-01-14T12:00:00+00:00\"]"

        it "history entry picks an earlier advice of the day by saved_at" $ do
            login
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "朝のアドバイス"
            insertAdvice "2024-01-14T12:00:00+00:00" "2024-01-01" "2024-01-14" "昼のアドバイス"
            request $ do
                setUrl (AdviceEntryR "2024-01-14")
                addGetParam "at" "2024-01-14T10:00:00+00:00"
            statusIs 200
            bodyContains "朝のアドバイス"

        it "history entry with an unknown saved_at returns 404" $ do
            login
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "朝のアドバイス"
            request $ do
                setUrl (AdviceEntryR "2024-01-14")
                addGetParam "at" "2024-01-15T10:00:00+00:00"
            statusIs 404

        it "history entry lists the follow-ups asked about it" $ do
            login
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "テストアドバイス"
            runDB $ rawExecute
                "INSERT INTO advice_followups (advice_saved_at, asked_at, question, answer) VALUES (?, ?, ?, ?)"
                [ toPersistValue ("2024-01-14T10:00:00+00:00" :: Text)
                , toPersistValue ("2024-01-14T11:00:00+00:00" :: Text)
                , toPersistValue ("なぜ眠りが浅い？" :: Text)
                , toPersistValue ("飲酒の翌日だからです。" :: Text) ]
            get (AdviceEntryR "2024-01-14")
            statusIs 200
            bodyContains "\"question\":\"なぜ眠りが浅い？\""
            bodyContains "\"answer\":\"飲酒の翌日だからです。\""

        it "follow-up without a question returns 400" $ do
            login
            insertAdvice "2024-01-14T10:00:00+00:00" "2024-01-01" "2024-01-14" "テストアドバイス"
            postFollowup "{\"saved_at\":\"2024-01-14T10:00:00+00:00\",\"question\":\"  \"}"
            statusIs 400
            bodyContains "\"error_code\":\"bad_question\""

        it "follow-up on an unknown advice returns 404" $ do
            login
            postFollowup "{\"saved_at\":\"2024-01-14T10:00:00+00:00\",\"question\":\"why?\"}"
            statusIs 404

        it "history entry invalid date returns 400" $ do
            login
            get (AdviceEntryR "not-a-date")
            statusIs 400

        it "history entry not found returns 404" $ do
            login
            get (AdviceEntryR "2024-01-01")
            statusIs 404

-- helpers ----------------------------------------------------------------

-- | Insert a job directly into the foundation's TVar.
insertJob :: Text -> JobStatus -> Text -> Maybe AdviceError -> YesodExample App ()
insertJob jid st advice merr = do
    app <- getTestYesod
    now <- liftIO getCurrentTime
    let period = A.object ["start" .= ("2024-01-01" :: Text), "end" .= ("2024-01-14" :: Text), "days" .= (14 :: Int)]
        job = AdviceJob jid now st period A.Null advice merr Nothing
    liftIO $ atomically $ modifyTVar' (appAdviceJobs app) (M.insert jid job)

postFollowup :: ByteString -> YesodExample App ()
postFollowup body = request $ do
    setMethod "POST"
    setUrl AdviceFollowupR
    addTokenFromCookie
    setRequestBody (fromStrict body)
    addRequestHeader ("Content-Type", "application/json")

insertAdvice :: Text -> Text -> Text -> Text -> YesodExample App ()
insertAdvice savedAt ps pe content = runDB $ rawExecute
    "INSERT INTO advice_history (saved_at, period_start, period_end, content) VALUES (?, ?, ?, ?)"
    [toPersistValue savedAt, toPersistValue ps, toPersistValue pe, toPersistValue content]

insertSyncLog :: Text -> Text -> YesodExample App ()
insertSyncLog metric syncedAt = runDB $ rawExecute
    "INSERT OR REPLACE INTO sync_log (metric, last_synced_day, last_synced_at) VALUES (?, ?, ?)"
    [toPersistValue metric, toPersistValue (take 10 syncedAt), toPersistValue syncedAt]

insertMetric :: Text -> Text -> Maybe Double -> Text -> YesodExample App ()
insertMetric metric day score dataJson = runDB $ rawExecute
    "INSERT OR REPLACE INTO daily_metrics (metric, day, score, data_json, synced_at) VALUES (?, ?, ?, ?, ?)"
    [ toPersistValue metric, toPersistValue day, toPersistValue score
    , toPersistValue dataJson, toPersistValue ("2024-01-10T00:00:00+00:00" :: Text) ]

-- | Insert a sleep period whose data_json carries the fields the API projects.
insertSleepPeriod :: Text -> Text -> Text -> Text -> YesodExample App ()
insertSleepPeriod ouraId day bedtimeStart sleepType = runDB $ rawExecute
    "INSERT OR REPLACE INTO sleep_periods (id, day, bedtime_start, bedtime_end, type, data_json, synced_at) VALUES (?, ?, ?, ?, ?, ?, ?)"
    [ toPersistValue ouraId, toPersistValue day
    , toPersistValue bedtimeStart, toPersistValue bedtimeStart
    , toPersistValue sleepType
    , toPersistValue (decodeUtf8 (toStrict (A.encode (A.object
        [ "id" .= ouraId, "day" .= day, "type" .= sleepType
        , "bedtime_start" .= bedtimeStart, "bedtime_end" .= bedtimeStart
        , "sleep_phase_5_min" .= ("4123" :: Text)
        , "sleep_phase_30_sec" .= ("44444444" :: Text)
        ]))))
    , toPersistValue ("2024-01-10T00:00:00+00:00" :: Text) ]

insertHr :: Text -> Int -> Text -> YesodExample App ()
insertHr ts bpm day = runDB $ rawExecute
    "INSERT INTO heartrate (timestamp, bpm, day) VALUES (?, ?, ?)"
    [toPersistValue ts, toPersistValue bpm, toPersistValue day]
