# The generator admits only these schema keywords; evaluate every admitted one.
def valid($s):
  if $s | has("oneOf") then . as $v | [ $s.oneOf[] | . as $branch | select($v | valid($branch)) ] | length == 1
  elif $s.type == "object" then
    . as $v | type == "object" and
    (($s.required // []) | all(.[]; . as $key | $v | has($key))) and
    (($s.additionalProperties != false) or (($v | keys) - ($s.properties | keys) | length == 0)) and
    ($s.properties | to_entries | all(.[]; . as $p | (($v | has($p.key)) | not) or ($v[$p.key] | valid($p.value))))
  elif $s.type == "string" then
    type == "string" and ((length >= ($s.minLength // 0))) and (($s | has("enum") | not) or (. as $v | $s.enum | index($v) != null))
  elif $s.type == "integer" then type == "number" and floor == .
  elif $s.type == "array" then type == "array" and length >= ($s.minItems // 0) and all(.[]; valid($s.items))
  else false end;
($document[0].paths["/prompts/ticket-classification"].post.responses[$status]) as $response |
(if $status == "200" then "application/json" else "application/problem+json" end) as $media |
valid($response.content[$media].schema) and
(if $status == "200" then ($expect == "" or
  (if $expect == "billing" then .outcome == "classified" and .category == "billing" and .urgency == "normal" and .prompt_revision == "triage-1"
   elif $expect == "technical" then .outcome == "classified" and .category == "technical" and .urgency == "urgent" and .prompt_revision == "triage-1"
   elif $expect == "review_required" then .outcome == "review_required" and .prompt_revision == "triage-1"
   else .outcome == $expect end))
 else .status == ($status | tonumber) and ($expect == "" or .type == $expect) end)
