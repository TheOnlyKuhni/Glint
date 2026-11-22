#!/bin/zsh
# End-to-end check of a running Glint Cloud Worker. Start one with a tiny quota first:
#   npx wrangler dev --local --port 8787 --test-scheduled --var QUOTA_BYTES:3000 --var MAX_FILE_BYTES:2500
# then run: BASE=http://localhost:8787 test/smoke.sh
set -u
BASE=${BASE:-http://localhost:8787}
tmp=$(mktemp -d)
fails=0
check() { if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1: expected '$3', got '$2'"; fails=$((fails + 1)); fi }
status() { curl -s -o "$tmp/body" -w '%{http_code}' "$@"; }

head -c 1000 /dev/urandom > "$tmp/a.png"
head -c 1500 /dev/urandom > "$tmp/b.mp4"
head -c 2600 /dev/urandom > "$tmp/big.png"

token=$(curl -s -X POST "$BASE/v1/register" | sed -E 's/.*"token":"([^"]+)".*/\1/')
[[ $token == gc_* ]]; check "register gives a token" $? 0
auth=(-H "Authorization: Bearer $token")

check "usage needs a token" "$(status "$BASE/v1/usage")" 401
check "usage starts empty" "$(status "${auth[@]}" "$BASE/v1/usage"; grep -o '"used":0' "$tmp/body")" '200"used":0'

check "upload png" "$(status "${auth[@]}" -X POST -H 'X-Glint-Filename: Screenshot%202026.png' --data-binary @"$tmp/a.png" "$BASE/v1/uploads")" 201
id=$(sed -E 's/.*"id":"([^"]+)".*/\1/' "$tmp/body")
check "share page" "$(status "$BASE/$id")" 200
grep -q "og:image" "$tmp/body"; check "share page has a preview image" $? 0
grep -q "Screenshot 2026.png" "$tmp/body"; check "share page shows the name" $? 0
check "file" "$(status "$BASE/$id.png")" 200
cmp -s "$tmp/body" "$tmp/a.png"; check "file is the uploaded bytes" $? 0
check "range request" "$(curl -s -o /dev/null -w '%{http_code} %{size_download}' -H 'Range: bytes=10-19' "$BASE/$id.png")" "206 10"
check "download disposition" "$(curl -s -D - -o /dev/null "$BASE/$id.png?download" | grep -ci '^content-disposition: attachment')" 1

check "upload mp4" "$(status "${auth[@]}" -X POST -H 'X-Glint-Filename: rec.mp4' --data-binary @"$tmp/b.mp4" "$BASE/v1/uploads")" 201
vid=$(sed -E 's/.*"id":"([^"]+)".*/\1/' "$tmp/body")
grep -q "<video" <(curl -s "$BASE/$vid"); check "video page has a player" $? 0

check "largest upload" "$(status "${auth[@]}" "$BASE/v1/usage"; grep -o '"largestUpload":1500' "$tmp/body")" '200"largestUpload":1500'
check "request more space" "$(status "${auth[@]}" -X POST -H 'Content-Type: application/json' -d '{"message":"smoke test"}' "$BASE/v1/space-request")" 201
check "only once a day" "$(status "${auth[@]}" -X POST -d '{}' "$BASE/v1/space-request")" 429
grep -q '"spaceRequestedAt":"20' <(curl -s "${auth[@]}" "$BASE/v1/usage"); check "usage shows the request" $? 0
check "over quota is refused" "$(status "${auth[@]}" -X POST -H 'X-Glint-Filename: c.png' --data-binary @"$tmp/a.png" "$BASE/v1/uploads"; grep -o quota_exceeded "$tmp/body")" "413quota_exceeded"
check "too large is refused" "$(status "${auth[@]}" -X POST -H 'X-Glint-Filename: big.png' --data-binary @"$tmp/big.png" "$BASE/v1/uploads"; grep -o file_too_large "$tmp/body")" "413file_too_large"
check "html is refused" "$(status "${auth[@]}" -X POST -H 'X-Glint-Filename: x.html' --data-binary @"$tmp/a.png" "$BASE/v1/uploads")" 415

check "delete one" "$(status "${auth[@]}" -X DELETE "$BASE/v1/uploads/$id")" 200
check "deleted link is gone" "$(status "$BASE/$id")" 410
check "space is given back" "$(status "${auth[@]}" "$BASE/v1/usage"; grep -o '"used":1500' "$tmp/body")" '200"used":1500'
check "another token can't delete" "$(status -H "Authorization: Bearer gc_nope" -X DELETE "$BASE/v1/uploads/$vid")" 401
check "delete all" "$(status "${auth[@]}" -X DELETE "$BASE/v1/uploads"; grep -o '"deleted":1' "$tmp/body")" '200"deleted":1'
check "usage is empty again" "$(status "${auth[@]}" "$BASE/v1/usage"; grep -o '"used":0,"quota":3000,"uploads":0' "$tmp/body")" '200"used":0,"quota":3000,"uploads":0'
check "unknown id" "$(status "$BASE/AAAAAAAAAA")" 410
check "terms page" "$(status "$BASE/terms")" 200

rm -rf "$tmp"
print "\n$fails failed"
exit $fails
