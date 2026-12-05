{-# LANGUAGE NoImplicitPrelude #-}

-- | The static subsite, served so that a browser always revalidates and an
-- ETag always matches the bytes it is sent with.
--
-- The frontend is plain ES modules imported by fixed URLs (@./charts.js@), so
-- nothing busts a cached copy: yesod-static's one-year max-age kept the old
-- modules running against a new index.html until a hard reload. Hence
-- @Cache-Control: no-cache@, with each file revalidated by its ETag.
--
-- That only works if the ETag names the content actually sent. yesod-static
-- gets this wrong in both of its modes:
--
-- * 'Yesod.Static.static' hashes every file once at startup, so a file edited
--   while the server runs keeps its old ETag and is answered 304 with the
--   stale copy.
-- * 'Yesod.Static.staticDevel' also hashes at startup, and drops the ETag once
--   the file's mtime differs from a baseline, but takes that baseline at the
--   file's first request, not at hashing time. A file changed between startup
--   and its first request (a @git checkout@) is then served with its new
--   content under the old content's hash, indefinitely. A browser caching
--   that pair sends the hash back after the next restart, the restart hashes
--   the file back to the same value, and the 304 pins the wrong module.
--
-- So the hash here is keyed by the file's mtime and size, and computed again
-- whenever either changes. It is also quoted, as RFC 9110 spells an entity
-- tag; yesod-static sent it bare. Beyond following the spec, that makes every
-- ETag a browser cached from yesod-static fail to match once, so a copy
-- pinned by the bug above is fetched afresh rather than kept.
module StaticETag
    ( revalidatingStatic
    , newETagLookup
    ) where

import ClassyPrelude
import qualified Data.ByteString.Lazy as L
import qualified Data.Map.Strict as M
import System.Directory (getFileSize, getModificationTime)
import WaiAppStatic.Storage.Filesystem (ETagLookup, webAppSettingsWithLookup)
import WaiAppStatic.Types (MaxAge (NoCache), ssMaxAge)
import Yesod.Static (Static (..), base64md5)

-- | The static subsite for a directory: no-cache, with 'newETagLookup'.
revalidatingStatic :: FilePath -> IO Static
revalidatingStatic dir = do
    etags <- newETagLookup
    return $ Static (webAppSettingsWithLookup dir etags) { ssMaxAge = NoCache }

-- | When the file was last written, and how long it is.
type Stamp = (UTCTime, Integer)

-- | The ETag of a file (the base64 of its MD5, quoted), remembered
-- for as long as its mtime and size stay the same. The stamp is read before
-- the content, so a write landing in between leaves a stale stamp, which only
-- costs one more hash on the next request; never a hash filed under a stamp
-- newer than its content. A file that cannot be read gets no ETag.
newETagLookup :: IO ETagLookup
newETagLookup = do
    cache <- newIORef (M.empty :: Map FilePath (Stamp, ByteString))
    return $ \path -> handleAny (const (return Nothing)) $ do
        stamp <- (,) <$> getModificationTime path <*> getFileSize path
        cached <- M.lookup path <$> readIORef cache
        case cached of
            Just (seen, etag) | seen == stamp -> return (Just etag)
            _ -> do
                etag <- quoted . base64md5 . L.fromStrict <$> readFile path
                atomicModifyIORef' cache (\m -> (M.insert path (stamp, etag) m, ()))
                return (Just etag)

quoted :: String -> ByteString
quoted h = encodeUtf8 (pack ("\"" <> h <> "\""))
