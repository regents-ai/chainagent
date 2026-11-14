#!/bin/sh
# Puts each concept into one file that opens from disk: shared styles and behaviour, then the concept's own.
cd "$(dirname "$0")" || exit 1
for n in 1 2 3; do
  title=$(sed -n '1s|^/\* *\(.*\) *\*/$|\1|p' "c$n.css" | sed 's/ *$//')
  {
    printf '<!doctype html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">\n<meta name="color-scheme" content="light dark">\n<title>%s</title>\n<style>\n' "$title"
    cat core.css "c$n.css"
    printf '</style>\n</head>\n<body class="c%s">\n<script>\n' "$n"
    cat data.js
    printf '</script>\n<script>\n'
    cat core.js
    printf '</script>\n<script>\n'
    cat "c$n.js"
    printf '</script>\n</body>\n</html>\n'
  } > "../concept-$n.html"
done
