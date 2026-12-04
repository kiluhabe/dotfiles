# Input:  {"threads": gh-review-threads output, "findings": findings.json or null}
# Output: markdown to put after the PR description in glow: failing CI with
# the reviewer's analysis once it is in, then comments and reviews by others
# quoted verbatim, oldest first. Empty when there is neither.

def quote: split("\n") | map("> " + .) | join("\n");

(.findings.ci_failures // []) as $analysis
| [ if (.threads.ci_failures // []) != [] then
      "## CI 失敗\n\n"
      + (.threads.ci_failures
         | map(. as $f
               | ($analysis | map(select(.name == $f.name and .url == $f.url)) | first) as $a
               | "- **\(.name)**: \(if .url then "[実行結果](\(.url))" else "リンク無し" end)\n"
                 + "  - 原因: \($a.cause // "分析待ち" | gsub("\n"; "\n    "))")
         | join("\n"))
    else empty end,
    if (.threads.timeline // []) != [] then
      "## コメントとレビュー\n\n"
      + (.threads.timeline
         | map("### @\(.author) · \(.created_at[0:16] | sub("T"; " ")) UTC · "
               + (if .kind == "review" then .state else "comment" end)
               + "\n\n" + (if .body == "" then "_(本文なし)_" else (.body | quote) end))
         | join("\n\n"))
    else empty end ]
| if . == [] then "" else "\n\n" + join("\n\n") + "\n" end
