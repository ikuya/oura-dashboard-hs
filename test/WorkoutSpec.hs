{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE LambdaCase        #-}

module WorkoutSpec (spec) where

import ClassyPrelude
import Test.Hspec
import Database.Persist.Sqlite (runSqlite, runMigrationSilent)
import qualified Data.Aeson as A
import qualified Data.Aeson.KeyMap as KM
import Data.Aeson ((.=))

import DateText
import Metric
import Model (migrateAll)
import Db (replaceEvents, upsertHeartrateBatch)
import Workout (getWorkoutHeartrate)
import Zones (tokyo)

spec :: Spec
spec =
    describe "workout heart rate" $ do
        it "averages the samples between each workout's start and end" $ do
            rows <- runMem $ do
                _ <- upsertHeartrateBatch tokyo
                    [ ("2024-01-13T00:59:59.000Z", Just 200) -- before
                    , ("2024-01-13T01:00:00.000Z", Just 100)
                    , ("2024-01-13T01:15:00.500Z", Just 110)
                    , ("2024-01-13T01:30:01.000Z", Just 200) ] -- after
                _ <- replaceEvents Workouts (DateRange "2024-01-13" "2024-01-13")
                    [ workout "w1" "2024-01-13T10:00:00+09:00" "2024-01-13T10:30:00+09:00"
                    , workout "none" "2024-01-13T20:00:00+09:00" "2024-01-13T20:30:00+09:00" ]
                getWorkoutHeartrate (DateRange "2024-01-13" "2024-01-13")
            map (field "id") rows `shouldBe` [Just (A.String "w1")]
            map (field "average_bpm") rows `shouldBe` [Just (A.Number 105)]
            map (field "samples") rows `shouldBe` [Just (A.Number 2)]
  where
    runMem action = runSqlite ":memory:" $ do
        _ <- runMigrationSilent migrateAll
        action

    field key = \case
        A.Object o -> KM.lookup key o
        _          -> Nothing

workout :: Text -> Text -> Text -> A.Value
workout ouraId start end = A.object
    [ "id" .= ouraId, "day" .= take 10 start, "activity" .= ("walking" :: Text)
    , "start_datetime" .= start, "end_datetime" .= end ]
