#!/usr/bin/env bash
# The index of OpenKumite's pak builders, index.json: every version of each, where its file is and its SHA-256.
#   ./index.sh update        add the new releases of the builders in the index
#   ./index.sh check OLD     OLD: the index before the change. Is the index sound, is all that was published still there
#                            and the same, and is every new version the file it says?
# Needs gh (signed in), jq, curl and unzip.
set -euo pipefail
cd "$(dirname "$0")"
CDN=https://download.openkumiteengine.dev/builders
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

sum() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1; }

# The entry of the version VERSION of the builder ID, made from the file at URL.
entry() { # ID VERSION URL
  local file=$work/file sha size
  curl -fsSL --retry 3 --proto '=https' --max-filesize 104857600 -o "$file" --url "$3" </dev/null || return 1
  sha=$(sum "$file"); size=$(wc -c < "$file" | tr -d ' ')
  unzip -p "$file" manifest.json > "$work/manifest" || return 1
  jq -e --arg i "$1" --arg v "$2" '.id == $i and .version == $v' "$work/manifest" >/dev/null || { echo "$1 $2: its file is another builder's or version's" >&2; return 1; }
  jq -c --arg s "$sha" --argjson b "$size" --arg u "$3" --arg w "$CDN/$sha.builder" \
    '{version, api, size: $b, sha256: $s, games: [.games[].name], url: $u, web: $w}' "$work/manifest"
}

update() {
  local failed=0 id repo version digest url old new
  while IFS=$'\t' read -r id repo; do
    # (a pre-release is not offered: it stays out)
    if ! gh api --paginate "repos/$repo/releases" --jq '.[] | select((.draft or .prerelease) | not) | .tag_name as $t | .assets[] | select(.name == "'"$id"'.builder") | [$t, .digest // "-", .browser_download_url] | @tsv' > "$work/releases"; then
      echo "::warning::$repo could not be read"; failed=1; continue
    fi
    while IFS=$'\t' read -r version digest url; do
      # (one odd tag stops no other builder)
      [[ "$version" =~ ^v[0-9]{1,9}\.[0-9]{1,9}\.[0-9]{1,9}$ ]] || { echo "::warning::$id: a release is not vX.Y.Z"; failed=1; continue; }
      version=${version#v}
      old=$(jq -r --arg i "$id" --arg v "$version" '.builders[] | select(.id == $i) | .releases[] | select(.version == $v) | .sha256' index.json)
      if [ -n "$old" ]; then
        [ "sha256:$old" = "$digest" ] || { echo "::warning::$id $version: its file is not the one published any more"; failed=1; }
        continue
      fi
      if ! new=$(entry "$id" "$version" "$url"); then echo "::warning::$id $version was not added"; failed=1; continue; fi
      # (what `check` refuses would hold back the other builders too)
      if ! jq -e --arg i "$id" --argjson n "$new" '[.builders[] | select(.id != $i) | .releases[].games[]? | ascii_downcase] as $others | [$n.games[] | ascii_downcase] | any(IN($others[])) | not' index.json >/dev/null; then echo "::warning::$id $version has a game of another builder"; failed=1; continue; fi
      jq --arg i "$id" --argjson n "$new" '(.builders[] | select(.id == $i) | .releases) |= (. + [$n] | sort_by(.version | split("-")[0] | split(".") | map(tonumber)) | reverse)' index.json > "$work/index"
      cat "$work/index" > index.json
      echo "$id $version"
    done < "$work/releases"
  done < <(jq -r '.builders[] | [.id, .repo] | @tsv' index.json)
  return $failed
}

check() {
  jq -e '
    (keys == ["builders"]) and
    ([.builders[].id] | . == unique) and
    all(.builders[]; (keys == ["id", "releases", "repo"]) and
      (.id | test("^[a-z0-9_]{1,32}\\z")) and (.repo | test("^[A-Za-z0-9-]+/[A-Za-z0-9_-]+\\z")) and
      ([.releases[].version] | length == (unique | length)) and
      all(.releases[]; .version | test("^[0-9]{1,9}\\.[0-9]{1,9}\\.[0-9]{1,9}\\z")))' index.json >/dev/null || { echo "index.json is not sound: ids in order and once, versions X.Y.Z and once" >&2; return 1; }
  # what was published stays as it is (a builder withdrawn or moved on purpose: whoever merges it has seen this)
  jq -r --slurpfile old "$1" '. as $new | $old[0].builders[] | . as $b | [$new.builders[] | select(.id == $b.id and .repo == $b.repo)] as $now
    | if $now == [] then "\($b.id): the builder or its repository" else $b.releases[] | . as $o | select($now[0].releases | index([$o]) | not) | "\($b.id) \(.version)" end' index.json > "$work/changed"
  [ ! -s "$work/changed" ] || { echo "changed or gone (or this branch is behind main: bring it up to date):" >&2; cat "$work/changed" >&2; return 1; }
  # one game, one builder: a builder of another's game could write into its pak
  jq -r '[.builders[] | .id as $i | [.releases[].games[]?] | unique[] | {game: ., id: $i}] | group_by(.game | ascii_downcase)[] | select(length > 1) | "\(.[0].game): \(map(.id) | join(", "))"' index.json > "$work/twice"
  [ ! -s "$work/twice" ] || { echo "a game of more than one builder:" >&2; cat "$work/twice" >&2; return 1; }
  # a new one is what its file says
  jq -r --slurpfile old "$1" '([$old[0].builders[] | .id as $i | .releases[] | [$i, .version]]) as $had
    | .builders[] | .id as $i | .repo as $r | .releases[] | select([$i, .version] as $k | $had | index([$k]) | not) | [$i, $r, .version, .url, tojson] | join("\u001f")' index.json > "$work/new"
  local id repo version url said
  while IFS=$'\x1f' read -r id repo version url said; do
    [ "$url" = "https://github.com/$repo/releases/download/v$version/$id.builder" ] || { echo "$id $version: its file is no release of $repo" >&2; return 1; }
    [ "$(entry "$id" "$version" "$url" | jq -S .)" = "$(jq -S . <<<"$said")" ] || { echo "$id $version: the index says something else than its file" >&2; return 1; }
    echo "$id $version is right"
  done < "$work/new"
}

case "${1:-}" in update) update ;; check) check "$2" ;; *) sed -n '2,6p' "$0"; exit 2 ;; esac
