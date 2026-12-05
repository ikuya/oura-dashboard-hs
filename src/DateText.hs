{-# LANGUAGE NoImplicitPrelude          #-}
{-# LANGUAGE OverloadedStrings          #-}
{-# LANGUAGE DerivingStrategies         #-}
{-# LANGUAGE GeneralizedNewtypeDeriving #-}

-- | @YYYY-MM-DD@ text is the app's date currency: it is what the Oura API
-- takes, what the DB stores and what the JSON API returns. Keeping the format
-- string and the conversions here means every layer agrees on them.
module DateText
    ( DayText (..)
    , DateRange (..)
    , parseDayText
    , parseDay
    , formatDay
    , addDaysT
    , Zone
    , zoneName
    , zoneTZ
    , parseZone
    , dayIn
    , todayIn
    , dayStartUtc
    , parseInstant
    ) where

import ClassyPrelude
import Data.Aeson          (ToJSON)
import Data.Char           (isDigit)
import qualified Data.Text as T
import Data.Time.Calendar  (addDays)
import Data.Time.Format.ISO8601 (iso8601ParseM)
import Data.Time.LocalTime (LocalTime (..), ZonedTime, localDay, midnight,
                            localTimeToUTC, utc, zonedTimeToUTC)
import Data.Time.Zones     (TZ, localTimeToUTCTZ, utcToLocalTimeTZ)
import Data.Time.Zones.All (tzByName)
import Database.Persist.Sql (PersistField, PersistFieldSql)

-- | A calendar day as the @YYYY-MM-DD@ string the DB and both APIs speak.
--
-- 'Ord' is the underlying text order, which for this format is chronological —
-- the sync layer compares and takes @min@/@max@ of days throughout.
newtype DayText = DayText { unDayText :: Text }
    deriving stock   (Show)
    deriving newtype (Eq, Ord, IsString, ToJSON, PersistField, PersistFieldSql)

-- | An inclusive day range. Every fetch window and backfill gap is one; as a
-- record rather than a pair, the ends cannot be swapped by accident.
data DateRange = DateRange
    { rangeStart :: DayText
    , rangeEnd   :: DayText
    } deriving (Eq, Show)

dayFormat :: String
dayFormat = "%Y-%m-%d"

-- | Accept a @YYYY-MM-DD@ string from outside the app (a URL segment, a query
-- parameter, a request body field).
--
-- Two checks, for two different reasons. The shape check keeps the text
-- canonical, so that the 'Ord' instance
-- stays chronological and the DB's string comparisons mean what they say.
-- The calendar check rejects a well-shaped but impossible date such as
-- @1999-13-45@, which is what makes 'parseDay' total for every 'DayText' that
-- entered the app through here.
parseDayText :: Text -> Maybe DayText
parseDayText t = case T.splitOn "-" t of
    [y, m, d] | T.length y == 4 && T.length m == 2 && T.length d == 2
              , all (T.all isDigit) [y, m, d]
              , isJust (parseDayMaybe t) -> Just (DayText t)
    _ -> Nothing

-- | Parse to a 'Day' for calendar arithmetic. Every date reaching this point
-- is read back from the DB, produced by 'formatDay', or validated by
-- 'parseDayText', so a parse failure is a bug rather than untrusted input.
parseDay :: DayText -> Day
parseDay (DayText t) =
    fromMaybe (error ("invalid date: " <> unpack t)) (parseDayMaybe t)

parseDayMaybe :: Text -> Maybe Day
parseDayMaybe = parseTimeM True defaultTimeLocale dayFormat . unpack

formatDay :: Day -> DayText
formatDay = DayText . pack . formatTime defaultTimeLocale dayFormat

-- | Shift a day by a number of days.
addDaysT :: Integer -> DayText -> DayText
addDaysT n = formatDay . addDays n . parseDay

-- | The time zone the app's days are counted in: the @TIMEZONE@ setting, an
-- IANA name such as @Asia/Tokyo@. It decides what "today" is for the web and
-- the cron jobs alike, which day a heart rate sample belongs to, and which day
-- an advice was saved on. The zone data is compiled in (the @tz@ package), so
-- daylight saving time is followed without reading the system's zoneinfo.
data Zone = Zone
    { zoneName :: Text
    -- ^ The IANA name, as configured.
    , zoneTZ   :: TZ
    }

instance Eq Zone where
    a == b = zoneName a == zoneName b

instance Show Zone where
    show = unpack . zoneName

-- | Look up an IANA zone name; 'Nothing' for a name the zone data lacks.
parseZone :: Text -> Maybe Zone
parseZone name = Zone name <$> tzByName (encodeUtf8 name)

-- | The day an instant falls on in the zone.
dayIn :: Zone -> UTCTime -> DayText
dayIn zone = formatDay . localDay . utcToLocalTimeTZ (zoneTZ zone)

-- | The current date in the zone.
todayIn :: MonadIO m => Zone -> m DayText
todayIn zone = dayIn zone <$> liftIO getCurrentTime

-- | The instant a day starts in the zone; the next day's start ends it.
dayStartUtc :: Zone -> DayText -> UTCTime
dayStartUtc zone day =
    localTimeToUTCTZ (zoneTZ zone) (LocalTime (parseDay day) midnight)

-- | An ISO 8601 timestamp as the instant it names. The offset may be @Z@ or
-- @+09:00@; one without an offset is read as UTC, as the Oura API reads its
-- own datetime parameters.
parseInstant :: Text -> Maybe UTCTime
parseInstant t =
    asum [ iso8601ParseM s
         , zonedTimeToUTC <$> (iso8601ParseM s :: Maybe ZonedTime)
         , localTimeToUTC utc <$> iso8601ParseM s ]
  where
    s = unpack t
