# Input:  plan.json
# Output: the text of drafts.md, one marker line per editable body. The user
# edits the bodies between markers; drafts-import.jq reads them back.

def section($marker; $body): "<!-- gh-review:\($marker) -->\n\($body)\n";

[ "<!-- 区切り行（gh-review: で始まるコメント）は消さないでください。本文を空にしたコメントと返信は送りません。 -->\n",
  section("body"; .body // ""),
  (.comments // [] | to_entries[]
   | section("comment \(.key) \(.value.path):\(.value.line) \(.value.side // "RIGHT")"; .value.body)),
  (.replies // [] | to_entries[]
   | section("reply \(.key) to:\(.value.comment_id)"; .value.body))
] | join("\n")
