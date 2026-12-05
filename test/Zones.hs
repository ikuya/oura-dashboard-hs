{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | Zones for the specs. Most specs file days in UTC, so that a timestamp's
-- own date is its day; the zone-aware ones use Tokyo (no DST) and New York
-- (DST).
module Zones (utcZone, tokyo, newYork) where

import ClassyPrelude

import DateText (Zone, parseZone)

zone :: Text -> Zone
zone name = fromMaybe (error ("unknown zone: " <> unpack name)) (parseZone name)

utcZone, tokyo, newYork :: Zone
utcZone = zone "UTC"
tokyo   = zone "Asia/Tokyo"
newYork = zone "America/New_York"
