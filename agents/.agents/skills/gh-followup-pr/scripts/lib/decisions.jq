# Input:  {"status": one PR's status (status.jq), "source": decisions.src.md,
#          "selected": selected.json}
# Output: {"text": decisions.md, "warnings": [...]} or {"error": ...}
# Puts the PR's own heading on top and replaces every line that is just
# {{quote <root_id>}} with that point's comments, word for word, so that what
# the user reads is never retyped, shortened or summarised. A "<" outside code
# is escaped, since glow drops what looks like an HTML tag (Map<String>).

def visible_tags:
  reduce split("\n")[] as $line ({fence: null, out: []};
    ($line | capture("\\A {0,3}(?<mark>`{3,}|~{3,})(?<rest>.*)\\z") // null) as $f
    | .fence as $open
    | if $open then
        .out += [$line]
        | if $f and ($f.mark | startswith($open)) and ($f.rest | test("\\A\\s*\\z")) then .fence = null else . end
      elif $f then .out += [$line] | .fence = $f.mark
      else .out += [$line | gsub("(?<code>`+[^`]*`+)|<"; .code // "\\<")]
      end)
  | .out | join("\n");
def quoted: gsub("\r\n"; "\n") | visible_tags | split("\n") | map(if . == "" then ">" else "> " + . end) | join("\n");
def quote_id: (capture("\\A\\s*\\{\\{\\s*quote\\s+(?<id>[^}\\s]+)\\s*\\}\\}\\s*\\z") // {id: null}).id;
def rendered:
  "`\(if .path then "\(.path):\(.line)" else .kind end)`\n\n"
  + ([.comments[] | "@\(.author) (\(.created_at)):\n\n\(.body | quoted)"] | join("\n\n"));

.status as $pr
| .selected as $selected
| ($selected | map(.url) | index($pr.url)) as $at
| (.source | gsub("\r\n"; "\n") | split("\n")) as $lines
| [$lines[] | quote_id | select(. != null)] as $ids
| ($pr.points | INDEX(.root_id | tostring)) as $points
| [$ids[] | select($points[.] == null)] as $unknown
| if $at == null then {error: "\($pr.url) is not in selected.json"}
  elif $unknown != [] then {error: "no such point in this PR: \($unknown | join(", "))"}
  elif any($lines[]; test("\\{\\{\\s*quote") and quote_id == null) then
    {error: "{{quote <root_id>}} has to be alone on its line"}
  else {
    text: (["# [\($at + 1)/\($selected | length)] \($pr.title)", "", "\($pr.repo)#\($pr.number)  ", $pr.url, ""]
      + [$lines[]
         | quote_id as $id
         | if $id then "", ($points[$id] | rendered), "" else . end]
      | join("\n")),
    warnings: (
      [$pr.points[] | select(.open and (.root_id | tostring | IN($ids[]) | not))
       | "open point \(.root_id) by @\(.comments[0].author) is not quoted"]
      + ([$pr.points[] | select(.kind == "issue_comment" and .comments[0].bot and (.comments[0].acked | not)
                                and (.root_id | tostring | IN($ids[]) | not))
          | "\(.root_id) by @\(.comments[0].author)"]
         | if . == [] then [] else ["bot comments not quoted (fine for CI notices; quote any that is up for decision): \(join(", "))"] end)
      + [$selected[] | select(.url != $pr.url) | . as $other
         | select($lines | any(.[]; contains($other.url) or test("#\($other.number)(?![0-9])")))
         | "mentions another PR of this run: \(.repo)#\(.number)"])
  } end
