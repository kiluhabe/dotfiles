# Input:  {"plan": plan.json, "text": edited drafts.md}
# Output: plan.json with each body replaced by the edited text, or
# {"error": ...} when something the user typed would be lost or the markers no
# longer match the plan. Bodies are kept verbatim apart from blank lines
# around them and CRLF line ends; a comment or reply left empty is dropped.

def trim_blank_lines: sub("\\A([ \\t]*\\n)+"; "") | sub("(\\n[ \\t]*)+\\z"; "");
def blank: test("\\A\\s*\\z");

.plan as $p
| ("\n" + (.text | gsub("\r\n"; "\n") | sub("\r\\z"; "")) | split("\n<!-- gh-review:")) as $parts
| [$parts[1:][]
   | (index("\n") // length) as $nl
   | .[0:$nl] as $header
   | ($header | index("-->")) as $end
   | {key: ($header[0:$end] | sub("\\s+\\z"; "") | split(" ")[0:2] | join(" ")),
      after: ($header[$end + 3:] // ""),
      text: (.[$nl + 1:] | trim_blank_lines | if blank then "" else . end)}] as $sections
| (["body"]
   + [range($p.comments // [] | length) | "comment \(.)"]
   + [range($p.replies // [] | length) | "reply \(.)"]) as $expected
| ($sections | map(.key)) as $got
| ($sections | map(select(.after | blank | not) | .key)) as $junk
| if $parts[0] | split("\n") | any(.[]; (blank or test("\\A\\s*<!--.*-->\\s*\\z")) | not) then
    {error: "drafts.md: text before the first marker would be lost; move it into a section"}
  elif $junk != [] then
    {error: "drafts.md: text on a marker line after -->: \($junk | join(", "))"}
  elif $got != $expected then
    {error: "drafts.md markers changed; expected [\($expected | join(", "))], got [\($got | join(", "))]"}
  else
    ($sections | map({(.key): .text}) | add) as $t
    | if $t["body"] == "" and $p.event == "REQUEST_CHANGES" then
        {error: "drafts.md: the review body is empty, but REQUEST_CHANGES needs one"}
      else
        $p
        | .body = $t["body"]
        | .comments = [(.comments // []) | to_entries[] | select($t["comment \(.key)"] != "") | .value.body = $t["comment \(.key)"] | .value]
        | .replies = [(.replies // []) | to_entries[] | select($t["reply \(.key)"] != "") | .value.body = $t["reply \(.key)"] | .value]
      end
  end
