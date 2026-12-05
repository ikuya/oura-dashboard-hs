{-# LANGUAGE NoImplicitPrelude #-}
{-# LANGUAGE OverloadedStrings #-}

-- | The static files' ETags must name the bytes they are sent with, however
-- the file changes while the server runs.
module StaticETagSpec (spec) where

import ClassyPrelude
import Test.Hspec
import Data.Time.Clock (addUTCTime)
import System.Directory (getModificationTime, setModificationTime)
import qualified Data.ByteString.Lazy as L
import Yesod.Static (base64md5)

import StaticETag (newETagLookup)

-- | The ETag for these bytes: the base64 of their MD5, quoted.
md5Of :: ByteString -> ByteString
md5Of b = encodeUtf8 (pack ("\"" <> base64md5 (L.fromStrict b) <> "\""))

-- | A temporary file, closed so the test can write it by path.
withJsFile :: (FilePath -> IO a) -> IO a
withJsFile act = withSystemTempFile "etag.js" (\path h -> hClose h >> act path)

spec :: Spec
spec = describe "newETagLookup" $ do
    it "hashes the content the file has now" $ withJsFile $ \path -> do
        etagOf <- newETagLookup
        writeFile path "old"
        etagOf path `shouldReturn` Just (md5Of "old")
        writeFile path "new content"
        etagOf path `shouldReturn` Just (md5Of "new content")

    it "follows a change made before the first request" $ withJsFile $ \path -> do
        -- yesod-static's staticDevel hashed here and served "new" under "old"'s hash.
        writeFile path "old"
        etagOf <- newETagLookup
        writeFile path "new"
        etagOf path `shouldReturn` Just (md5Of "new")

    it "rehashes a same-size rewrite once the mtime moves" $ withJsFile $ \path -> do
        etagOf <- newETagLookup
        writeFile path "aaa"
        _ <- etagOf path
        t <- getModificationTime path
        writeFile path "bbb"
        setModificationTime path (addUTCTime 1 t)
        etagOf path `shouldReturn` Just (md5Of "bbb")

    it "gives no ETag for a missing file" $ do
        etagOf <- newETagLookup
        etagOf "/nonexistent/etag.js" `shouldReturn` Nothing
