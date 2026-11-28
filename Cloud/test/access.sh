#!/bin/zsh
# End-to-end check of "who can see": only me, password, invite links, the library's controls. Start a Worker first
# (as for smoke.sh), then run: BASE=http://localhost:8787 test/access.sh
set -u
BASE=${BASE:-http://localhost:8787}
tmp=$(mktemp -d)
fails=0
check() { if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1: expected '$3', got '$2'"; fails=$((fails + 1)); fi }
status() { curl -s -o "$tmp/body" -w '%{http_code}' "$@"; }
field() { sed -E "s/.*\"$1\":\"([^\"]+)\".*/\\1/" "$tmp/body"; }
put() { status "${a[@]}" -X PUT -H 'Content-Type: application/json' -d "$2" "$BASE/v1/uploads/$1/access"; }
head -c 1000 /dev/urandom > "$tmp/a.png"

A=$(curl -s -X POST "$BASE/v1/register" | sed -E 's/.*"token":"([^"]+)".*/\1/'); a=(-H "Authorization: Bearer $A")
status "${a[@]}" -X POST -H 'X-Glint-Filename: a.png' --data-binary @"$tmp/a.png" "$BASE/v1/uploads" >/dev/null; id=$(field id)

check "private" "$(put $id '{"visibility":"private"}'; grep -o '"visibility":"private"' "$tmp/body")" '200"visibility":"private"'
check "private page is locked" "$(status "$BASE/$id"; grep -o 'This file is private' "$tmp/body")" "401This file is private"
check "private file is refused" "$(status "$BASE/$id.png")" 403
check "private report form is locked" "$(status "$BASE/$id/report")" 401
check "uploads list shows it" "$(status "${a[@]}" "$BASE/v1/uploads"; grep -o '"visibility":"private"' "$tmp/body")" '200"visibility":"private"'

status "${a[@]}" -X POST "$BASE/v1/account/pairing" >/dev/null; code=$(field code)
check "signing in from the locked page returns to the file" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -c "$tmp/owner" -X POST -d "code=$code&next=/$id" "$BASE/pair")" "303 $BASE/$id"
check "owner sees the page" "$(status -b "$tmp/owner" "$BASE/$id")" 200
grep -q 'og:image' "$tmp/body"; check "no link preview for private files" $? 1
check "owner gets the file" "$(curl -s -o /dev/null -w '%{http_code} %{header_json}' -b "$tmp/owner" "$BASE/$id.png" | grep -o '^200\|private, no-store' | tr '\n' ' ')" "200 private, no-store "

check "password needs one" "$(put $id '{"visibility":"password"}')" 400
check "password" "$(put $id '{"visibility":"password","password":"secret12"}')" 200
check "password page asks" "$(status "$BASE/$id"; grep -o 'needs a password' "$tmp/body")" "401needs a password"
check "wrong password" "$(status -X POST -d 'password=nope' "$BASE/$id/unlock")" 403
check "right password" "$(curl -s -o /dev/null -w '%{http_code}' -c "$tmp/viewer" -X POST -d 'password=secret12' "$BASE/$id/unlock")" 303
check "viewer sees the page" "$(status -b "$tmp/viewer" "$BASE/$id")" 200
check "viewer gets the file" "$(status -b "$tmp/viewer" "$BASE/$id.png")" 200
check "new password" "$(put $id '{"visibility":"password","password":"another1"}')" 200
check "old password's cookie stops working" "$(status -b "$tmp/viewer" "$BASE/$id")" 401
check "keeping the password" "$(put $id '{"visibility":"password"}')" 200

check "invited people" "$(put $id '{"visibility":"invite"}')" 200
check "invite link" "$(status "${a[@]}" -X POST -H 'Content-Type: application/json' -d '{"label":"Alex"}' "$BASE/v1/uploads/$id/invites")" 201
invite=$(field url); inviteID=$(field id)
check "invite page is locked without it" "$(status "$BASE/$id"; grep -o 'invited people' "$tmp/body")" "401invited people"
check "opening the invite" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -A 'iPhone Safari/1' -c "$tmp/guest" "$invite")" "303 $BASE/$id"
check "guest sees the page" "$(status -b "$tmp/guest" "$BASE/$id")" 200
check "guest opening it again" "$(curl -s -o /dev/null -w '%{http_code}' -b "$tmp/guest" "$invite")" 303
check "another browser can't use it" "$(status "$invite"; grep -o 'already opened' "$tmp/body")" "403already opened"
check "invite shows who opened it" "$(status "${a[@]}" "$BASE/v1/uploads/$id/access"; grep -o '"claimedBy":"Safari on iPhone"' "$tmp/body")" '200"claimedBy":"Safari on iPhone"'
check "revoking the invite" "$(status "${a[@]}" -X DELETE "$BASE/v1/uploads/$id/invites/$inviteID")" 200
check "guest loses access" "$(status -b "$tmp/guest" "$BASE/$id")" 401

check "library can make it public" "$(curl -s -o /dev/null -w '%{http_code}' -b "$tmp/owner" -X POST -d 'visibility=public' "$BASE/library/access/$id")" 303
check "public again" "$(status "$BASE/$id"; grep -c 'og:image' "$tmp/body")" "2001"
check "library shows the setting" "$(status -b "$tmp/owner" "$BASE/library"; grep -o 'title="Who can see it: Anyone with the link"' "$tmp/body" | head -1)" '200title="Who can see it: Anyone with the link"'

check "upload straight to private" "$(status "${a[@]}" -X POST -H 'X-Glint-Filename: b.png' -H 'X-Glint-Visibility: private' --data-binary @"$tmp/a.png" "$BASE/v1/uploads"; grep -o '"visibility":"private"' "$tmp/body")" '201"visibility":"private"'
check "it's locked" "$(status "$BASE/$(field id)")" 401
check "upload straight to password" "$(status "${a[@]}" -X POST -H 'X-Glint-Filename: c.png' -H 'X-Glint-Visibility: password' -H 'X-Glint-Password: p%C3%A4ss%201' --data-binary @"$tmp/a.png" "$BASE/v1/uploads"; grep -o '"visibility":"password"' "$tmp/body")" '201"visibility":"password"'
pid=$(field id)
check "its password works" "$(curl -s -o /dev/null -w '%{http_code}' -X POST --data-urlencode 'password=päss 1' "$BASE/$pid/unlock")" 303
check "a too short password makes it private" "$(status "${a[@]}" -X POST -H 'X-Glint-Filename: d.png' -H 'X-Glint-Visibility: password' -H 'X-Glint-Password: ab' --data-binary @"$tmp/a.png" "$BASE/v1/uploads"; grep -o '"visibility":"private"' "$tmp/body")" '201"visibility":"private"'

check "someone else's upload can't be changed" "$(status -H "Authorization: Bearer $(curl -s -X POST "$BASE/v1/register" | sed -E 's/.*"token":"([^"]+)".*/\1/')" -X PUT -H 'Content-Type: application/json' -d '{"visibility":"public"}' "$BASE/v1/uploads/$id/access")" 404

rm -rf "$tmp"
print "\n$fails failed"
exit $fails
