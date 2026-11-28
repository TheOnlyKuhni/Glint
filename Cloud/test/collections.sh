#!/bin/zsh
# End-to-end check of collections: making them, their pages and files, who can see them, the library's tools.
# Start a Worker first (with --var REGISTRATIONS_PER_IP_PER_DAY:50), then run: BASE=http://localhost:8787 test/collections.sh
set -u
BASE=${BASE:-http://localhost:8787}
tmp=$(mktemp -d)
fails=0
check() { if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1: expected '$3', got '$2'"; fails=$((fails + 1)); fi }
status() { curl -s -o "$tmp/body" -w '%{http_code}' "$@"; }
field() { sed -E "s/.*\"$1\":\"([^\"]+)\".*/\\1/" "$tmp/body"; }
register() { curl -s -X POST "$BASE/v1/register" | sed -E 's/.*"token":"([^"]+)".*/\1/'; }
upload() { status "${a[@]}" -X POST -H "X-Glint-Filename: $1" --data-binary @"$tmp/a.png" "$BASE/v1/uploads" >/dev/null; field id; }
json() { status "${a[@]}" -X "$1" -H 'Content-Type: application/json' -d "$3" "$BASE$2"; }
head -c 1000 /dev/urandom > "$tmp/a.png"

A=$(register); a=(-H "Authorization: Bearer $A")
one=$(upload one.png); two=$(upload two.png); three=$(upload three.png)

check "new collection" "$(json POST /v1/collections "{\"name\":\"Bug report\",\"uploadIDs\":[\"$one\",\"$two\"]}"; grep -o '"count":2' "$tmp/body")" '201"count":2'
cid=$(field id)
check "collection page" "$(status "$BASE/c/$cid"; grep -o 'one.png' "$tmp/body" | head -1)" "200one.png"
grep -q 'og:image' "$tmp/body"; check "public collection has a preview" $? 0
grep -q 'Rename' "$tmp/body"; check "no owner tools for others" $? 1
check "item page" "$(status "$BASE/c/$cid/$two"; grep -o 'Previous' "$tmp/body" | head -1)" "200Previous"
check "item file" "$(status "$BASE/c/$cid/$one.png")" 200
cmp -s "$tmp/body" "$tmp/a.png"; check "item file is the upload" $? 0
check "file outside the collection" "$(status "$BASE/c/$cid/$three")" 410

json PUT "/v1/uploads/$one/access" '{"visibility":"private"}' >/dev/null
check "private file is locked on its own" "$(status "$BASE/$one")" 401
check "but visible through the public collection" "$(status "$BASE/c/$cid/$one.png")" 200

check "private collection" "$(json PUT "/v1/collections/$cid/access" '{"visibility":"private"}')" 200
check "private collection is locked" "$(status "$BASE/c/$cid"; grep -o 'This collection is private' "$tmp/body")" "401This collection is private"
check "and so are its files" "$(status "$BASE/c/$cid/$two.png")" 403
check "password collection" "$(json PUT "/v1/collections/$cid/access" '{"visibility":"password","password":"secret12"}')" 200
check "password opens it" "$(curl -s -o /dev/null -w '%{http_code}' -c "$tmp/viewer" -X POST -d 'password=secret12' "$BASE/c/$cid/unlock")" 303
check "viewer sees the files" "$(status -b "$tmp/viewer" "$BASE/c/$cid/$two.png")" 200
json PUT "/v1/collections/$cid/access" '{"visibility":"invite"}' >/dev/null
check "collection invite" "$(json POST "/v1/collections/$cid/invites" '{"label":"Sam"}')" 201
check "invite opens it" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -c "$tmp/guest" "$(field url)")" "303 $BASE/c/$cid"
check "guest sees it" "$(status -b "$tmp/guest" "$BASE/c/$cid")" 200

status "${a[@]}" -X POST "$BASE/v1/account/pairing" >/dev/null
curl -s -o /dev/null -c "$tmp/owner" -X POST -d "code=$(field code)" "$BASE/pair"
check "owner sees the tools" "$(status -b "$tmp/owner" "$BASE/c/$cid"; grep -o 'Rename' "$tmp/body" | head -1)" "200Rename"
check "library lists the collection" "$(status -b "$tmp/owner" "$BASE/library"; grep -o 'Bug report' "$tmp/body" | head -1)" "200Bug report"
check "library makes a collection" "$(curl -s -o /dev/null -w '%{http_code}' -b "$tmp/owner" -X POST -d "collection=new&name=From+the+web&upload=$two&upload=$three" "$BASE/library/collect")" 303
check "it has both files" "$(json GET /v1/collections ''; grep -o '"name":"From the web","url":"[^"]*","count":2' "$tmp/body" | grep -c count)" "2001"
check "library adds to an existing one" "$(curl -s -o /dev/null -w '%{http_code}' -b "$tmp/owner" -X POST -d "collection=$cid&upload=$three" "$BASE/library/collect")" 303
check "library removes a file" "$(curl -s -o /dev/null -w '%{http_code}' -b "$tmp/owner" -X POST "$BASE/library/collections/$cid/remove/$one")" 303
check "two files left" "$(json GET "/v1/collections/$cid" ''; grep -o '"count":2' "$tmp/body")" '200"count":2'
check "rename" "$(json PUT "/v1/collections/$cid" '{"name":"Login bug"}'; grep -o '"name":"Login bug"' "$tmp/body")" '200"name":"Login bug"'

status "${a[@]}" -X DELETE "$BASE/v1/uploads/$two" >/dev/null
check "a deleted upload leaves its collections" "$(json GET "/v1/collections/$cid" ''; grep -o '"count":1' "$tmp/body")" '200"count":1'

B=$(register)
check "others' uploads can't be collected" "$(status -H "Authorization: Bearer $B" -X POST -H 'Content-Type: application/json' -d "{\"name\":\"Theft\",\"uploadIDs\":[\"$one\"]}" "$BASE/v1/collections"; grep -o '"count":0' "$tmp/body")" '201"count":0'
check "others can't change it" "$(status -H "Authorization: Bearer $B" -X DELETE "$BASE/v1/collections/$cid")" 404

check "owner downloads a private file" "$(status "${a[@]}" "$BASE/v1/uploads/$one/file")" 200
check "others can't" "$(status -H "Authorization: Bearer $B" "$BASE/v1/uploads/$one/file")" 404
check "delete the collection" "$(json DELETE "/v1/collections/$cid" '')" 200
check "its link is gone" "$(status "$BASE/c/$cid")" 404
check "its files stay" "$(status -b "$tmp/owner" "$BASE/$three")" 200

rm -rf "$tmp"
print "\n$fails failed"
exit $fails
