{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | "Different from usual" days: the nights when two or more of the signals
-- that move together with a cold or built-up fatigue (temperature deviation
-- up, nightly HRV down, lowest heart rate up, respiratory rate up) sit well
-- outside the user's own recent range.
--
-- Each signal is set against the mean and standard deviation of the
-- 'baselineDays' before the day. This is a notice that the body is reading
-- unlike its usual self, not a medical judgement, and is worded that way
-- wherever it is shown.
--
-- The same rule runs in the browser (@static/charts/earlywarning.js@) for the
-- banner and the chart bands; the constants and the test cases in
-- @test/EarlyWarningSpec.hs@ and @test/js/earlywarning.test.mjs@ are kept
-- identical so the two agree.
module EarlyWarning
    ( Signal (..)
    , allSignals
    , signalName
    , Deviation (..)
    , Warning (..)
    , baselineDays
    , minBaselineValues
    , zThreshold
    , minSignals
    , earlyWarnings
    ) where

import ClassyPrelude
import qualified Data.Aeson      as A
import qualified Data.Map.Strict as M

import DateText (DayText, addDaysT)

data Signal = TemperatureDeviation | NightlyHrv | LowestHeartRate | RespiratoryRate
    deriving (Eq, Ord, Show, Enum, Bounded)

allSignals :: [Signal]
allSignals = [minBound .. maxBound]

-- | The field the value comes from, which is also its name in the payload.
signalName :: Signal -> Text
signalName TemperatureDeviation = "temperature_deviation"
signalName NightlyHrv           = "average_hrv"
signalName LowestHeartRate      = "lowest_heart_rate"
signalName RespiratoryRate      = "average_breath"

-- | +1 where a rise is the unwelcome direction, -1 where a fall is. A move
-- the other way (a higher HRV, say) is never a warning however large.
unwelcomeSign :: Signal -> Double
unwelcomeSign NightlyHrv = -1
unwelcomeSign _          = 1

-- | The window the usual range is taken from, ending the day before.
baselineDays :: Integer
baselineDays = 28

-- | A window this sparse (a ring left off for weeks) says too little about
-- "usual". The same as the dashboard's card baselines.
minBaselineValues :: Int
minBaselineValues = 7

-- | How many standard deviations, in the unwelcome direction, count as out of
-- the usual range.
zThreshold :: Double
zThreshold = 1.5

-- | How many signals must be out of range on the same day. One alone moves
-- too often on its own (a late meal, a hot room) to say much.
minSignals :: Int
minSignals = 2

-- | One signal out of its usual range on a day. 'devZ' keeps its sign, so a
-- fallen HRV has a negative z.
data Deviation = Deviation
    { devSignal :: Signal
    , devValue  :: Double
    , devMean   :: Double
    , devZ      :: Double
    } deriving (Eq, Show)

data Warning = Warning
    { warningDay        :: DayText
    , warningDeviations :: [Deviation]
    } deriving (Eq, Show)

instance A.ToJSON Deviation where
    toJSON d = A.object
        [ "signal"        A..= signalName (devSignal d)
        , "value"         A..= round2 (devValue d)
        , "baseline_mean" A..= round2 (devMean d)
        , "z"             A..= round2 (devZ d)
        ]
      where
        round2 :: Double -> Double
        round2 x = fromIntegral (round (x * 100) :: Integer) / 100

instance A.ToJSON Warning where
    toJSON w = A.object
        [ "day"     A..= warningDay w
        , "signals" A..= warningDeviations w ]

-- | The warnings among @days@, given each signal's value by day. The series
-- must reach 'baselineDays' before the first day for it to have a baseline.
earlyWarnings :: Map Signal (Map DayText Double) -> [DayText] -> [Warning]
earlyWarnings series = mapMaybe warningOn
  where
    warningOn day =
        let devs = mapMaybe (deviation day) allSignals
        in if length devs >= minSignals then Just (Warning day devs) else Nothing

    deviation day signal = do
        byDay <- M.lookup signal series
        value <- M.lookup day byDay
        let past = mapMaybe (\k -> M.lookup (addDaysT (negate k) day) byDay) [1 .. baselineDays]
            n = fromIntegral (length past)
            mean = sum past / n
            sd = sqrt (sum (map (\v -> (v - mean) ^ (2 :: Int)) past) / n)
        guard (length past >= minBaselineValues && sd > 0)
        let z = (value - mean) / sd
        guard (z * unwelcomeSign signal >= zThreshold)
        pure (Deviation signal value mean z)
