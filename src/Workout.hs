{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Reads for the workout analysis.
module Workout
    ( getWorkoutHeartrate
    ) where

import ClassyPrelude.Yesod
import qualified Data.Aeson     as A
import Database.Persist.Sql (Single (..), rawSql)

import DateText (DateRange (..))
import Metric   (EventKind (..), eventKindName)

-- | The mean heart rate over each workout starting in the range, with the
-- number of samples behind it. A workout with no sample is left out. Averaged
-- here because the raw samples of a long range run to hundreds of thousands.
--
-- Stored timestamps are UTC with milliseconds, which @strftime@ turns the
-- workout's offset times into, so the text comparison is time order and uses
-- the timestamp index. @CROSS JOIN@ keeps the workouts as the outer loop.
getWorkoutHeartrate
    :: (MonadIO m) => DateRange -> ReaderT SqlBackend m [A.Value]
getWorkoutHeartrate (DateRange start end) = do
    rows <- rawSql
        "SELECT e.id, AVG(h.bpm), COUNT(*) FROM oura_events e CROSS JOIN heartrate h \
        \ON h.timestamp >= strftime('%Y-%m-%dT%H:%M:%fZ', json_extract(e.data_json, '$.start_datetime')) \
        \AND h.timestamp <= strftime('%Y-%m-%dT%H:%M:%fZ', json_extract(e.data_json, '$.end_datetime')) \
        \WHERE e.kind = ? AND e.day >= ? AND e.day <= ? GROUP BY e.id ORDER BY e.day, e.id"
        [ toPersistValue (eventKindName Workouts)
        , toPersistValue start, toPersistValue end ]
    return [ A.object [ "id" A..= (ouraId :: Text), "average_bpm" A..= (bpm :: Double)
                      , "samples" A..= (n :: Int) ]
           | (Single ouraId, Single bpm, Single n) <- rows ]
