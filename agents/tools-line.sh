#!/bin/bash
# shellcheck disable=SC2034
TOOLS_LINE_HINT='Write it as one line in the plain form, such as "tools: Read, Grep, Glob": plain names separated by commas, no quotes, brackets, parentheses or comment, and the next key or the closing --- on the line right after it.'

tools_line() {
  printf '%s\n' "$1" | tr -d '\r' | awk '
    NR == 1 { if ($0 != "---") { state = "none"; exit } opened = 1; next }
    $0 == "---" { closed = 1; exit }
    { lines[++n] = $0 }
    END {
      if (state != "" || !opened) { print "none"; exit }
      if (!closed) { print "unreadable"; exit }
      count = 0
      for (i = 1; i <= n; i++) if (lines[i] ~ /^tools[ \t]*:/) { count++; at = i }
      if (count == 0) { print "none"; exit }
      if (count > 1 || lines[at] !~ /^tools:([ \t]|$)/) { print "unreadable"; exit }
      value = lines[at]; sub(/^tools:/, "", value); gsub(/^[ \t]+|[ \t]+$/, "", value)
      after = at < n ? lines[at + 1] : "---"
      if (after != "---" && after !~ /^[A-Za-z_][A-Za-z0-9_-]*:([ \t]|$)/) { print "unreadable"; exit }
      if (value == "" || value == "~" || value == "null" || value == "Null" || value == "NULL") { print "none"; exit }
      m = split(value, parts, ",")
      for (j = 1; j <= m; j++) {
        entry = parts[j]; gsub(/^[ \t]+|[ \t]+$/, "", entry)
        if (entry !~ /^[A-Za-z0-9_*-]+$/) { print "unreadable"; exit }
        entries[j] = entry
      }
      print "list"
      for (j = 1; j <= m; j++) print entries[j]
    }'
}
