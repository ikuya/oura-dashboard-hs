{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The early-warning rule. test/js/earlywarning.test.mjs runs the same cases
-- against the browser's copy, so the two stay in step.
module EarlyWarningSpec (spec) where

import ClassyPrelude
import Test.Hspec
import qualified Data.Map.Strict as M

import DateText (DayText, addDaysT)
import EarlyWarning

day0 :: DayText
day0 = "2024-01-29"

-- | The 28 days before 'day0', alternating between the two values (so the
-- mean is their midpoint and the SD half their gap), then 'day0' itself.
series :: Double -> Double -> Double -> Map DayText Double
series a b today = M.fromList $
    (day0, today) : [ (addDaysT (negate k) day0, if even k then a else b) | k <- [1 .. 28] ]

-- | HRV 40/60 (mean 50, SD 10), lowest HR 50/54 (mean 52, SD 2),
-- temperature -0.1/0.1 (mean 0, SD 0.1), breath 14/15 (mean 14.5, SD 0.5).
baseline :: Double -> Double -> Double -> Double -> Map Signal (Map DayText Double)
baseline hrv lowest temp breath = M.fromList
    [ (NightlyHrv, series 40 60 hrv)
    , (LowestHeartRate, series 50 54 lowest)
    , (TemperatureDeviation, series (-0.1) 0.1 temp)
    , (RespiratoryRate, series 14 15 breath) ]

signalsOn :: Map Signal (Map DayText Double) -> [[Signal]]
signalsOn s = map (map devSignal . warningDeviations) (earlyWarnings s [day0])

spec :: Spec
spec = describe "earlyWarnings" $ do
    it "warns when two signals move the unwelcome way past 1.5 SD" $ do
        -- HRV 34: z = -1.6; lowest HR 55.2: z = +1.6.
        signalsOn (baseline 34 55.2 0.1 14.5) `shouldBe` [[NightlyHrv, LowestHeartRate]]
        case earlyWarnings (baseline 34 55.2 0.1 14.5) [day0] of
            [Warning d (hrv : _)] -> do
                d `shouldBe` day0
                devMean hrv `shouldBe` 50
                devZ hrv `shouldSatisfy` (\z -> abs (z + 1.6) < 1e-9)
            other -> expectationFailure (show other)
    it "is silent with only one signal out of range" $
        signalsOn (baseline 34 52 0 14.5) `shouldBe` []
    it "ignores a move the welcome way, however large" $
        -- HRV 80 is z = +3, which is good news, not a warning.
        signalsOn (baseline 80 55.2 0 14.5) `shouldBe` []
    it "counts temperature and breathing rises" $
        -- temperature 0.2: z = +2; breath 15.4: z = +1.8.
        signalsOn (baseline 50 52 0.2 15.4) `shouldBe` [[TemperatureDeviation, RespiratoryRate]]
    it "needs seven baseline days" $ do
        let sparse = M.map (M.filterWithKey (\d _ -> d == day0 || d > addDaysT (-7) day0))
                           (baseline 34 55.2 0.1 14.5)
        signalsOn sparse `shouldBe` []
