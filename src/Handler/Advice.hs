{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE MultiParamTypeClasses #-}
{-# LANGUAGE TypeFamilies      #-}

-- | Advice endpoints.
-- /api/advice/<seg> is served by getAdviceJobR, which treats seg == "history"
-- as the history-list endpoint and anything else as a job id.
module Handler.Advice where

import Import
import qualified Data.Aeson          as A
import qualified Data.Text           as T
import Database.Persist.Sql (runSqlPool)
import Control.Concurrent  (forkIO)
import Network.HTTP.Types (status202, status400, status404, status502)

import DateText        (DateRange (..), parseDayText, todayIn)
import Handler.Common  (jsonBodyOrEmpty)
import Json            (jsonLookup, jsonText)
import Language        (Language, parseLanguage)
import qualified Db
import qualified Advice
import Advice (JobStatus (..), AdviceJob (..), adviceErrorCode,
               adviceErrorDetail, adviceErrorMessage, statusText)

-- POST /api/advice — body @{"lang": "en"}@ picks the report's language;
-- without a supported one it is the @advice-language@ setting.
postAdviceR :: Handler Value
postAdviceR = do
    lang <- requestLang =<< jsonBodyOrEmpty
    today <- todayIn =<< getsYesod (appTimeZone . appSettings)
    now <- Db.nowIso
    (healthData, previous) <- runDB $
        (,) <$> Advice.buildHealthPayload today <*> Db.getAdviceBefore now

    -- 400 if there is no data at all.
    unless (Advice.hasHealthData healthData) $
        sendStatusJSON status400 $ A.object
            [ "error_code" A..= ("no_data" :: Text)
            , "error" A..= ("no data; run a sync first" :: Text) ]

    let prompt = Advice.buildAdvicePrompt lang previous healthData
        period = fromMaybe A.Null (jsonLookup "period" healthData)
        DateRange start end = Advice.advicePeriod today
    comparison <- runDB $
        Advice.adviceComparison (Advice.advicePeriod today) previous
    startJob prompt period comparison (Db.saveAdvice start end)

-- POST /api/advice-followups — body @{"saved_at": ..., "question": ...,
-- "lang": ...}@ asks a follow-up question about the advice saved at
-- @saved_at@. Answered by a job like a report, and saved with the advice, so
-- the history shows the questions and answers under it.
postAdviceFollowupR :: Handler Value
postAdviceFollowupR = do
    -- The body can be read only once, so the language comes from it too.
    body <- jsonBodyOrEmpty
    lang <- requestLang body
    let field k = jsonText =<< jsonLookup k body
        question = maybe "" T.strip (field "question")
    when (null question || length question > maxQuestionLength) $
        sendStatusJSON status400 $ A.object
            [ "error_code" A..= ("bad_question" :: Text)
            , "error" A..= ("question must be 1-" <> tshow maxQuestionLength <> " characters" :: Text) ]
    advice <- maybe (sendStatusJSON status404 (A.object ["error" A..= ("Advice not found" :: Text)]))
                    return
                =<< runDB (maybe (return Nothing) Db.getAdviceAt (field "saved_at"))
    let savedAt = Db.savedAdviceAt advice
        DateRange start end = Db.savedAdvicePeriod advice
    -- The data is rebuilt for the advice's period: what it was written from,
    -- give or take a sync that has since filled in its last days.
    (healthData, earlier) <- runDB $
        (,) <$> Advice.buildHealthPayload end <*> Db.getFollowups savedAt
    let prompt = Advice.buildFollowupPrompt lang advice earlier healthData question
        period = A.object ["start" A..= start, "end" A..= end, "days" A..= Advice.adviceDays]
    startJob prompt period A.Null (Db.saveFollowup savedAt question)

-- | The longest follow-up question accepted, in characters.
maxQuestionLength :: Int
maxQuestionLength = 1000

-- | Queue a job for the prompt, fork its worker, and answer 202 with its id.
-- @save@ stores the output on success and returns the stamp it was saved
-- under, which the job then reports as @saved_at@.
startJob :: Text -> Value -> Value -> (Text -> ReaderT SqlBackend IO Text) -> Handler Value
startJob prompt period comparison save = do
    app <- getYesod
    jid <- liftIO $ Advice.createAdviceJob (appAdviceJobs app) period comparison
    liftIO $ void $ forkIO $
        Advice.runAdviceJob (appPlainLogger app) (appAdviceJobs app) jid prompt
            (\out -> runSqlPool (save out) (appConnPool app))
    sendStatusJSON status202 (A.object ["job_id" A..= jid, "status" A..= ("queued" :: Text)])

-- GET /api/advice/<seg> — history list when seg == "history", else job status.
getAdviceJobR :: Text -> Handler Value
getAdviceJobR seg = do
    if seg == "history"
        then adviceHistoryList
        else adviceJobStatus seg

adviceJobStatus :: Text -> Handler Value
adviceJobStatus jid = do
    app <- getYesod
    mjob <- liftIO $ Advice.getJob (appAdviceJobs app) jid
    case mjob of
        Nothing -> sendStatusJSON status404 (A.object ["error" A..= ("Job not found" :: Text)])
        Just job -> do
            let base = [ "job_id" A..= jobId job
                       , "status" A..= statusText (jobStatus job)
                       , "period" A..= jobPeriod job ]
            case jobStatus job of
                Completed -> returnJson $ A.object (base ++
                    [ "advice"     A..= jobAdvice job
                    , "comparison" A..= jobComparison job
                    , "saved_at"   A..= jobSavedAt job ])
                Failed    -> sendStatusJSON status502 $
                    A.object (base ++
                        [ "error_code"   A..= fmap adviceErrorCode (jobError job)
                        , "error_detail" A..= (adviceErrorDetail =<< jobError job)
                        , "error"        A..= maybe "" adviceErrorMessage (jobError job) ])
                _         -> sendStatusJSON status202 (A.object base)

-- GET /api/advice/history
adviceHistoryList :: Handler Value
adviceHistoryList = do
    zone <- getsYesod (appTimeZone . appSettings)
    dates <- runDB (Db.getAdviceDates zone)
    returnJson dates

-- GET /api/advice/history/<date>[?at=<saved_at>] — the entry saved at @at@,
-- or the day's latest; @saved_ats@ lists every entry of the day to pick from.
getAdviceEntryR :: Text -> Handler Value
getAdviceEntryR raw = do
    day <- maybe (sendStatusJSON status400
                    (A.object ["error" A..= ("Invalid date format" :: Text)]))
                 return
                 (parseDayText raw)
    zone <- getsYesod (appTimeZone . appSettings)
    entries <- runDB $ Db.getAdviceForDate zone day
    mat <- lookupGetParam "at"
    let pick = maybe lastMay (\at -> find ((== at) . Db.savedAdviceAt)) mat
    case pick entries of
        Nothing -> sendStatusJSON status404
            (A.object ["error" A..= ("No advice for this date" :: Text)])
        Just entry -> do
            let range@(DateRange start end) = Db.savedAdvicePeriod entry
            (comparison, followups) <- runDB $ (,)
                <$> (Advice.adviceComparison range =<< Db.getAdviceBefore (Db.savedAdviceAt entry))
                <*> Db.getFollowups (Db.savedAdviceAt entry)
            returnJson $ A.object
                [ "advice"     A..= Db.savedAdviceContent entry
                , "period"     A..= A.object ["start" A..= start, "end" A..= end]
                , "saved_at"   A..= Db.savedAdviceAt entry
                , "saved_ats"  A..= map Db.savedAdviceAt entries
                , "comparison" A..= comparison
                , "followups"  A..=
                    [ A.object [ "asked_at" A..= Db.followupAskedAt f
                               , "question" A..= Db.followupQuestion f
                               , "answer"   A..= Db.followupAnswer f ]
                    | f <- followups ]
                ]

-- helpers ----------------------------------------------------------------

-- | The @lang@ of the request body, or the configured default when it is
-- missing or not a supported language.
requestLang :: Value -> Handler Language
requestLang body = do
    fallback <- appAdviceLang . appSettings <$> getYesod
    return $ fromMaybe fallback (parseLanguage =<< jsonText =<< jsonLookup "lang" body)

