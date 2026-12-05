{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | 'parseDayText' is the only gate between untrusted date text and the
-- partial 'parseDay', so its rejections are worth pinning down.
module DateTextSpec (spec) where

import ClassyPrelude
import Test.Hspec

import Data.Time (UTCTime (..), fromGregorian, secondsToDiffTime)

import DateText
import Zones (newYork, tokyo)

-- | An instant on a UTC calendar day, @h@ hours and @m@ minutes in.
at :: Integer -> Int -> Int -> Integer -> Integer -> UTCTime
at y mo d h m = UTCTime (fromGregorian y mo d) (secondsToDiffTime ((h * 60 + m) * 60))

spec :: Spec
spec = do
  zoneSpec
  describe "parseDayText" $ do
    it "accepts a well-formed day" $
        parseDayText "2024-01-31" `shouldBe` Just (DayText "2024-01-31")

    it "accepts a leap day that exists" $
        parseDayText "2024-02-29" `shouldBe` Just (DayText "2024-02-29")

    it "rejects a well-shaped but impossible date" $ do
        parseDayText "1999-13-45" `shouldBe` Nothing
        parseDayText "2020-02-30" `shouldBe` Nothing
        parseDayText "2023-02-29" `shouldBe` Nothing
        parseDayText "2020-00-10" `shouldBe` Nothing

    -- Unpadded or short components would break the text ordering DayText
    -- relies on, so they are rejected even though they name a real day.
    it "rejects non-canonical shapes" $ do
        parseDayText "2024-1-5" `shouldBe` Nothing
        parseDayText "24-01-05" `shouldBe` Nothing
        parseDayText "2024/01/05" `shouldBe` Nothing
        parseDayText "" `shouldBe` Nothing

    it "round-trips through parseDay" $
        (formatDay . parseDay <$> parseDayText "2024-01-31")
            `shouldBe` Just (DayText "2024-01-31")

zoneSpec :: Spec
zoneSpec = do
    describe "parseZone" $ do
        it "knows IANA names" $
            zoneName <$> parseZone "Asia/Tokyo" `shouldBe` Just "Asia/Tokyo"

        it "rejects a name the zone data lacks" $
            zoneName <$> parseZone "Asia/Nowhere" `shouldBe` Nothing

    describe "dayIn" $ do
        -- 15:00 UTC is midnight in Tokyo: where the UTC date used to split
        -- the heart rate day at 9:00.
        it "turns the day at the zone's midnight" $ do
            dayIn tokyo (at 2024 1 13 14 59) `shouldBe` "2024-01-13"
            dayIn tokyo (at 2024 1 13 15 0) `shouldBe` "2024-01-14"

        it "follows daylight saving time" $ do
            -- EST (-5) in winter, EDT (-4) in summer.
            dayIn newYork (at 2024 1 15 4 59) `shouldBe` "2024-01-14"
            dayIn newYork (at 2024 1 15 5 0) `shouldBe` "2024-01-15"
            dayIn newYork (at 2024 7 1 3 59) `shouldBe` "2024-06-30"
            dayIn newYork (at 2024 7 1 4 0) `shouldBe` "2024-07-01"

    describe "dayStartUtc" $ do
        it "is the zone's midnight in UTC" $
            dayStartUtc tokyo "2024-01-14" `shouldBe` at 2024 1 13 15 0

        it "uses the offset in force that day" $ do
            dayStartUtc newYork "2024-01-15" `shouldBe` at 2024 1 15 5 0
            dayStartUtc newYork "2024-07-01" `shouldBe` at 2024 7 1 4 0

    describe "parseInstant" $ do
        it "reads Z, an offset and fractional seconds" $ do
            parseInstant "2026-12-05T07:36:42.000Z" `shouldBe` Just (at 2026 12 5 7 36 `plus` 42)
            parseInstant "2024-01-14T05:05:00.5+09:00" `shouldBe` Just (at 2024 1 13 20 5 `plus` 0.5)

        it "reads a timestamp without an offset as UTC" $
            parseInstant "2024-01-01T00:00:00" `shouldBe` Just (at 2024 1 1 0 0)

        it "rejects anything else" $ do
            parseInstant "2024-01-01" `shouldBe` Nothing
            parseInstant "" `shouldBe` Nothing
  where
    plus (UTCTime d t) s = UTCTime d (t + s)
