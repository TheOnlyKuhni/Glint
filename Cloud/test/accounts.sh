#!/bin/zsh
# End-to-end check of accounts: devices, pairing, recovery key, joining, the library. Start a Worker first (as for
# smoke.sh), then run: BASE=http://localhost:8787 test/accounts.sh
set -u
BASE=${BASE:-http://localhost:8787}
tmp=$(mktemp -d)
fails=0
check() { if [[ "$2" == "$3" ]]; then print "ok   $1"; else print "FAIL $1: expected '$3', got '$2'"; fails=$((fails + 1)); fi }
status() { curl -s -o "$tmp/body" -w '%{http_code}' "$@"; }
field() { sed -E "s/.*\"$1\":\"([^\"]+)\".*/\\1/" "$tmp/body"; }
register() { curl -s -X POST "$BASE/v1/register" | sed -E 's/.*"token":"([^"]+)".*/\1/'; }

head -c 1000 /dev/urandom > "$tmp/a.png"
head -c 1500 /dev/urandom > "$tmp/b.mp4"
jar="$tmp/cookies"

A=$(register); a=(-H "Authorization: Bearer $A" -H "X-Glint-Device: Mac%20A")
check "Mac A uploads" "$(status "${a[@]}" -X POST -H 'X-Glint-Filename: a.png' --data-binary @"$tmp/a.png" "$BASE/v1/uploads")" 201
check "account has Mac A" "$(status "${a[@]}" "$BASE/v1/account"; grep -o '"name":"Mac A","current":true' "$tmp/body")" '200"name":"Mac A","current":true'

check "pairing code" "$(status "${a[@]}" -X POST "$BASE/v1/account/pairing")" 201
code=$(field code)
check "pair page" "$(status "$BASE/pair/$code")" 200
check "library needs sign-in" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' "$BASE/library")" "303 $BASE/login"
check "pairing signs the browser in" "$(status -c "$jar" -X POST -d "code=$code" "$BASE/pair"; grep -c . "$jar" >/dev/null && echo signed)" "303signed"
check "settings open on Devices" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -b "$jar" "$BASE/library/settings")" "303 $BASE/library/settings/devices"
check "devices settings list this Mac" "$(status -b "$jar" "$BASE/library/settings/devices"; grep -o 'Mac A' "$tmp/body" | head -1)" "200Mac A"
check "passkey settings" "$(status -b "$jar" "$BASE/library/settings/passkeys"; grep -o 'Add a Passkey' "$tmp/body" | head -1)" "200Add a Passkey"
check "library shows the upload" "$(status -b "$jar" "$BASE/library"; grep -o 'a.png' "$tmp/body" | head -1)" "200a.png"
check "code works only once" "$(status -X POST -d "code=$code" "$BASE/pair")" 400
check "cross-site posts are refused" "$(status -b "$jar" -H 'Origin: https://evil.example' -X POST "$BASE/logout")" 403
check "cross-site posts are refused (browser)" "$(status -b "$jar" -H 'Sec-Fetch-Site: cross-site' -X POST "$BASE/logout")" 403
check "account has two devices" "$(status "${a[@]}" "$BASE/v1/account"; grep -o '"kind":"browser"' "$tmp/body" | head -1)" '200"kind":"browser"'

check "Open Library link" "$(status "${a[@]}" -X POST "$BASE/v1/account/web-login")" 201
link=$(field url)
check "signed-in browser just opens the library" "$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -b "$jar" -c "$jar" "$link")" "303 $BASE/library"
check "no second device for it" "$(status "${a[@]}" "$BASE/v1/account"; grep -o '"kind":"browser"' "$tmp/body" | wc -l | tr -d ' ')" "2001"
status "${a[@]}" -X POST "$BASE/v1/account/web-login" >/dev/null; link=$(field url)
check "a new browser is signed in by the link" "$(curl -s -o /dev/null -w '%{http_code}' -c "$tmp/jar3" "$link"; grep -q gc_session "$tmp/jar3" && echo signed)" "303signed"
check "the link works once" "$(curl -s -o /dev/null -w '%{http_code}' -c "$tmp/jar4" "$link"; grep -q gc_session "$tmp/jar4" && echo signed)" "303"
check "recovery key" "$(status "${a[@]}" -X POST "$BASE/v1/account/recovery-key")" 201
key=$(field key)
check "recovery key signs a browser in" "$(curl -s -o /dev/null -w '%{http_code}' -c "$tmp/jar2" -X POST -d "key=$key" "$BASE/login/recover")" 303
check "wrong recovery key" "$(status -X POST -d "key=AAAA-BBBB" "$BASE/login/recover")" 400

B=$(register); b=(-H "Authorization: Bearer $B" -H "X-Glint-Device: Mac%20B")
check "Mac B uploads" "$(status "${b[@]}" -X POST -H 'X-Glint-Filename: b.mp4' --data-binary @"$tmp/b.mp4" "$BASE/v1/uploads")" 201
status "${a[@]}" -X POST "$BASE/v1/account/pairing" >/dev/null; code=$(field code)
check "Mac B joins A's account" "$(status "${b[@]}" -X POST -H 'Content-Type: application/json' -d "{\"code\":\"$code\"}" "$BASE/v1/account/join")" 200
B2=$(field token)
check "Mac B's old token is gone" "$(status "${b[@]}" "$BASE/v1/usage")" 401
check "uploads moved along" "$(status -H "Authorization: Bearer $B2" "$BASE/v1/usage"; grep -o '"used":2500,"quota":[0-9]*,"uploads":2' "$tmp/body" | cut -d, -f1)" '200"used":2500'
check "joining twice is refused" "$(status -H "Authorization: Bearer $B2" -X POST -H 'Content-Type: application/json' -d "{\"recoveryKey\":\"$key\"}" "$BASE/v1/account/join")" 409

status "${a[@]}" "$BASE/v1/account" >/dev/null
browser=$(grep -o '"id":"[A-Za-z0-9]*","kind":"browser"' "$tmp/body" | head -1 | sed -E 's/"id":"([^"]+)".*/\1/')
check "Mac A removes the first browser" "$(status "${a[@]}" -X DELETE "$BASE/v1/account/devices/$browser")" 200
check "removed browser is signed out" "$(curl -s -o /dev/null -w '%{http_code}' -b "$jar" "$BASE/library")" 303
status "${a[@]}" "$BASE/v1/account" >/dev/null
mine=$(grep -o '"id":"[A-Za-z0-9]*","kind":"mac","name":"Mac A","current":true' "$tmp/body" | sed -E 's/"id":"([^"]+)".*/\1/')
check "a device can't remove itself" "$(status "${a[@]}" -X DELETE "$BASE/v1/account/devices/$mine")" 409
check "sign out" "$(curl -s -o /dev/null -w '%{http_code}' -b "$tmp/jar2" -X POST "$BASE/logout")" 303
check "signed out browser can't open the library" "$(curl -s -o /dev/null -w '%{http_code}' -b "$tmp/jar2" "$BASE/library")" 303
check "passkey options need sign-in" "$(status -X POST "$BASE/webauthn/register/options")" 401
check "passkey sign-in options" "$(status -X POST "$BASE/webauthn/login/options"; grep -o '"rpId":"localhost"' "$tmp/body")" '200"rpId":"localhost"'

rm -rf "$tmp"
print "\n$fails failed"
exit $fails
