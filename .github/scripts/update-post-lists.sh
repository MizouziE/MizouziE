#!/usr/bin/env bash
# Rewrites the post lists in README.md from the site's RSS feeds.
# Feed content is untrusted, so nothing from it is echoed and every line is checked before it's written.
set -euo pipefail
shopt -s inherit_errexit

site='https://www.mizouzie.dev'
count=3
months=(Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec)

fail() {
  echo "::error::$1"
  exit 1
}

# Sets $key (sortable) and $when (Mon YYYY) from an RFC 822 pubDate
parse_date() {
  local re='^[A-Z][a-z]{2}, ([0-9]{1,2}) ([A-Z][a-z]{2}) ([0-9]{4}) ([0-9]{2}:[0-9]{2}:[0-9]{2}) '
  [[ $1 =~ $re ]] || return 1

  local day=${BASH_REMATCH[1]} month=${BASH_REMATCH[2]} year=${BASH_REMATCH[3]} time=${BASH_REMATCH[4]} i
  for i in "${!months[@]}"; do
    if [[ ${months[i]} == "$month" ]]; then
      printf -v key '%s%02d%02d%s' "$year" $((i + 1)) $((10#$day)) "$time"
      when="$month $year"
      return 0
    fi
  done

  return 1
}

# Only plain titles and links to this site's own section get through
check_post() {
  local section=$1 title=$2 link=$3
  local unsafe='[][<>`*_~\[:cntrl:]]'
  local link_re='^https://www\.mizouzie\.dev/'"$section"'/[a-z0-9-]+/$'

  [[ -n $title && ${#title} -le 120 && $title != *://* && ! $title =~ $unsafe ]] || return 1
  [[ $link =~ $link_re ]]
}

# Sets $posts to the newest $count items of a feed as markdown list lines
list_posts() {
  local section=$1 xml items keyed='' date title link n=0
  xml=$(curl --fail --silent --show-error --proto '=https' --max-time 20 --max-filesize 1000000 "$site/$section/index.xml") \
    || fail "Couldn't fetch the $section feed"
  items=$(yq -p xml -o json '[.rss.channel.item] | flatten' <<<"$xml" \
    | jq -r '.[] | select(type == "object") | [.pubDate, .title, .link] | @tsv') \
    || fail "Couldn't parse the $section feed"
  [[ -n $items ]] || fail "No posts found in the $section feed"

  while IFS=$'\t' read -r date title link; do
    parse_date "$date" || fail "Unexpected date in the $section feed"
    keyed+="$key"$'\t'"$when"$'\t'"$title"$'\t'"$link"$'\n'
  done <<<"$items"

  posts=''
  while IFS=$'\t' read -r _ when title link; do
    ((n++ < count)) || break
    check_post "$section" "$title" "$link" || fail "Unexpected title or link in the $section feed, item $n"
    posts+="- [$title]($link) <sub>$when</sub>"$'\n'
  done < <(sort -r <<<"${keyed%$'\n'}")

  posts=${posts%$'\n'}
}

# Swaps everything between a pair of marker comments, refusing if the markers aren't there exactly once
replace_block() {
  local readme=$1 tag=$2 lines=$3 tmp
  tmp=$(mktemp)

  TAG=$tag LINES=$lines awk '
    BEGIN { start = "<!-- " ENVIRON["TAG"] ":START -->"; end = "<!-- " ENVIRON["TAG"] ":END -->" }
    $0 == start { print; print ENVIRON["LINES"]; inside = 1; starts++; next }
    $0 == end { inside = 0; ends++ }
    !inside { print }
    END { exit (starts == 1 && ends == 1) ? 0 : 1 }
  ' "$readme" >"$tmp" || { rm -f "$tmp"; fail "Couldn't find the $tag markers in $readme"; }

  cat "$tmp" >"$readme"
  rm -f "$tmp"
}

main() {
  local readme=${1:-README.md}

  list_posts articles
  replace_block "$readme" ARTICLES-LIST "$posts"

  list_posts tldr
  replace_block "$readme" TLDR-LIST "$posts"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
