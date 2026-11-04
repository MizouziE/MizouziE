#!/usr/bin/env bash
# Rewrites the post lists in README.md from the site's RSS feeds.
# Feed content is untrusted, so nothing from it is echoed and every line is checked before it's written.
set -euo pipefail
shopt -s inherit_errexit

readme=README.md
site='https://www.mizouzie.dev'
count=3

fail() {
  echo "::error::$1"
  exit 1
}

# Titles can't carry brackets, angle brackets, backticks, emphasis markers, backslashes, control characters or URLs.
# Inside [...] a backslash is just a character, so \[:cntrl:] below is a literal backslash then the class.
check_title() {
  local unsafe='[][<>`*_~\[:cntrl:]]'
  [[ -n $1 && ${#1} -le 120 && $1 != *://* && ! $1 =~ $unsafe ]]
}

# Links must point at a post in this site's own section of the feed
check_link() {
  local section=$1 link=$2
  local link_re="^${site//./\\.}/$section/[a-z0-9-]+/\$"
  [[ $link =~ $link_re ]]
}

# Sets $posts to the newest $count items of a feed as markdown list lines.
# jq parses the dates strictly and its errors are silenced, as they'd quote feed content into the log.
list_posts() {
  local section=$1 xml items when title link n=0
  xml=$(curl --fail --silent --show-error --proto '=https' --max-time 20 --max-filesize 1000000 "$site/$section/index.xml") \
    || fail "Couldn't fetch the $section feed"
  items=$(yq -p xml -o json '[.rss.channel.item] | flatten' <<<"$xml" 2>/dev/null \
    | LC_ALL=C jq -r --argjson count "$count" '
        [.[] | select(type == "object") | {date: (.pubDate | strptime("%a, %d %b %Y %H:%M:%S %z")), title, link}]
        | sort_by(.date[0:6]) | reverse | .[:$count][]
        | [(.date | strftime("%b %Y")), .title, .link] | @tsv
      ' 2>/dev/null) \
    || fail "Couldn't parse the $section feed"
  [[ -n $items ]] || fail "No posts found in the $section feed"

  posts=''
  while IFS=$'\t' read -r when title link; do
    ((++n))
    check_title "$title" || fail "Unexpected title in the $section feed, item $n"
    check_link "$section" "$link" || fail "Unexpected link in the $section feed, item $n"
    posts+="- [$title]($link) <sub>$when</sub>"$'\n'
  done <<<"$items"

  posts=${posts%$'\n'}
}

# Swaps everything between a pair of marker comments, refusing if the markers aren't there exactly once
replace_block() {
  local tag=$1 lines=$2 tmp
  tmp=$(mktemp)

  TAG=$tag POSTS=$lines awk '
    BEGIN { start = "<!-- " ENVIRON["TAG"] ":START -->"; end = "<!-- " ENVIRON["TAG"] ":END -->" }
    $0 == start { print; print ENVIRON["POSTS"]; inside = 1; starts++; next }
    $0 == end { inside = 0; ends++ }
    !inside { print }
    END { exit (starts == 1 && ends == 1) ? 0 : 1 }
  ' "$readme" >"$tmp" || { rm -f "$tmp"; fail "Couldn't find the $tag markers in $readme"; }

  cat "$tmp" >"$readme"
  rm -f "$tmp"
}

main() {
  list_posts articles
  replace_block ARTICLES-LIST "$posts"

  list_posts tldr
  replace_block TLDR-LIST "$posts"
}

main
