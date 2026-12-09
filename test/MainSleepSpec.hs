{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Which period is a day's main sleep. test/js/mainperiod.test.mjs runs the
-- same cases against the browser's copy, so the two stay in step.
module MainSleepSpec (spec) where

import ClassyPrelude
import Test.Hspec
import qualified Data.Aeson as A
import Data.Aeson ((.=))

import Db (mainSleepPeriod)
import Json (jsonLookup, jsonText)

period :: Text -> Text -> Maybe Int -> A.Value
period ouraId kind seconds = A.object $
    [ "id" .= ouraId, "type" .= kind ]
    ++ [ "time_in_bed" .= s | Just s <- [seconds] ]

mainId :: [A.Value] -> Maybe Text
mainId = (jsonText <=< jsonLookup "id") <=< mainSleepPeriod

spec :: Spec
spec = describe "mainSleepPeriod" $ do
    it "prefers the long sleep over a longer period of another type" $
        mainId [period "nap" "sleep" (Just 30000), period "long" "long_sleep" (Just 20000)]
            `shouldBe` Just "long"
    it "takes the first long sleep over a longer second one" $
        mainId [period "a" "long_sleep" (Just 10000), period "b" "long_sleep" (Just 20000)]
            `shouldBe` Just "a"
    it "takes the longest period by time in bed without a long sleep" $
        mainId [period "short" "sleep" (Just 3000), period "longer" "sleep" (Just 9000)]
            `shouldBe` Just "longer"
    it "takes the first of equally long periods" $
        mainId [period "a" "sleep" (Just 5000), period "b" "sleep" (Just 5000)]
            `shouldBe` Just "a"
    it "counts a missing time in bed as zero" $
        mainId [period "unknown" "sleep" Nothing, period "known" "sleep" (Just 60)]
            `shouldBe` Just "known"
    it "never takes a late nap" $ do
        mainId [period "late" "late_nap" (Just 30000), period "sleep" "sleep" (Just 3000)]
            `shouldBe` Just "sleep"
        mainId [period "late" "late_nap" (Just 30000)] `shouldBe` Nothing
        mainId [] `shouldBe` Nothing
