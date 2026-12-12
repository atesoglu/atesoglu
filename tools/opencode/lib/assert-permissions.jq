# Asserts the effective permission tails produced by
# `opencode debug agents --standalone`.
#
# Provider policies are not exposed in this output; lib/assert-policies.jq
# checks them from `opencode debug config --standalone`.
#
# Input: the JSON array printed by that command.
# Output: an array of human-readable failures. An empty array means all checks
# passed. Use: jq -e 'length == 0' lib/assert-permissions.jq <agents.json>

def rules($id):
  [ .[] | select(.id == $id) | .permissions[] ];

def shell_rules($id):
  [ rules($id)[] | select(.action == "shell") ];

def edit_rules($id):
  [ rules($id)[] | select(.action == "edit") ];

def has_rule($id; $action; $resource; $effect):
  any(rules($id)[]; .action == $action and .resource == $resource and .effect == $effect);

def has_rule_matching($id; $action; $resource_regex; $effect):
  any(rules($id)[]; .action == $action and .effect == $effect and (.resource | test($resource_regex)));

def rule_index($id; $action; $resource; $effect):
  [ rules($id)[] ] as $all
  | [ range(0; ($all | length)) | select($all[.].action == $action and $all[.].resource == $resource and $all[.].effect == $effect) ]
  | first;

def last_is($id; $action; $resource; $effect):
  ([ rules($id)[] | select(.action == $action) ] | last) as $last_rule
  | if $last_rule == null then false
    else ($last_rule.resource == $resource and $last_rule.effect == $effect)
    end;

def star_deny_index($ruleset):
  [ range(0; ($ruleset | length)) | select($ruleset[.].resource == "*" and $ruleset[.].effect == "deny") ] | last;

def git_readonly:
  . == "git status *"
  or . == "git diff *"
  or . == "git log *"
  or . == "git show *"
  or . == "git branch"
  or . == "git branch --list *"
  or . == "git branch -v"
  or . == "git branch -vv"
  or . == "git remote -v";

def shell_star_deny_failures($id):
  shell_rules($id) as $shells
  | (star_deny_index($shells)) as $index
  | if $index == null then
      [ "\($id): missing shell * deny" ]
    else
      [ $shells[$index + 1:][]
        | select(.effect == "allow" and (.resource | git_readonly | not))
        | "\($id): unexpected shell allow after shell * deny: \(.resource)" ]
    end;

def plan_edit_failures:
  edit_rules("plan") as $edits
  | ([ range(0; ($edits | length)) | select($edits[.].resource == "*" and $edits[.].effect == "deny") ] | last) as $index
  | if $index == null then
      [ "plan: missing edit * deny" ]
    else
      [ $edits[$index + 1:][]
        | select((.effect == "allow" and (.resource | test("/\\.opencode/plan/\\*$") | not)) or .effect == "ask")
        | "plan: unexpected edit rule after edit * deny: \(.resource) \(.effect)" ]
    end;

def test_edit_allow:
  . == "test/*"
  or . == "tests/*"
  or . == "testdata/*"
  or . == "*/test/*"
  or . == "*/tests/*"
  or . == "*/testdata/*"
  or . == "*_test.go"
  or . == "*.test.*"
  or . == "*.spec.*";

def tester_edit_failures:
  edit_rules("tester") as $edits
  | ([ range(0; ($edits | length)) | select($edits[.].resource == "*" and $edits[.].effect == "deny") ] | last) as $index
  | if $index == null then
      [ "tester: missing edit * deny" ]
    else
      [ $edits[$index + 1:][]
        | select(.effect == "allow" and (.resource | test_edit_allow | not))
        | "tester: unexpected edit allow after edit * deny: \(.resource)" ]
    end;

def git_commit_failures($id):
  [ rules($id)[] ] as $all
  | ([ range(0; ($all | length)) | select($all[.].action == "shell" and $all[.].resource == "git add *" and $all[.].effect == "allow") ] | last) as $add
  | ([ range(0; ($all | length)) | select($all[.].action == "shell" and $all[.].resource == "git commit *" and $all[.].effect == "allow") ] | last) as $commit
  | ([ range(0; ($all | length)) | select($all[.].action == "shell" and $all[.].resource == "git commit *--amend*" and $all[.].effect == "ask") ] | last) as $amend
  | [
      (if $add == null then "\($id): missing git add allow" else empty end),
      (if $commit == null then "\($id): missing git commit allow" else empty end),
      (if $amend == null or $commit == null or $amend < $commit
       then "\($id): git commit --amend must ask after git commit allow"
       else empty end),
      (if has_rule($id; "shell"; "mkdir *"; "allow") then empty else "\($id): missing mkdir allow" end),
      (if has_rule($id; "shell"; "touch *"; "allow") then empty else "\($id): missing touch allow" end),
      (if has_rule($id; "shell"; "git push *"; "ask") then empty else "\($id): missing git push ask" end)
    ];

def subagent_order_failures($id):
  rule_index($id; "subagent"; "*"; "deny") as $deny
  | [
      (if $deny == null then "\($id): missing subagent * deny" else empty end),
      (if rule_index($id; "subagent"; "architect"; "allow") == null then "\($id): missing architect subagent allow" else empty end),
      (if rule_index($id; "subagent"; "implementer"; "allow") == null then "\($id): missing implementer subagent allow" else empty end),
      (if rule_index($id; "subagent"; "tester"; "allow") == null then "\($id): missing tester subagent allow" else empty end),
      (if rule_index($id; "subagent"; "reviewer"; "allow") == null then "\($id): missing reviewer subagent allow" else empty end),
      (if rule_index($id; "subagent"; "explore"; "allow") == null then "\($id): missing explore subagent allow" else empty end),
      (if rule_index($id; "subagent"; "general"; "allow") == null then "\($id): missing general subagent allow" else empty end)
    ];

[
  shell_star_deny_failures("plan")[],
  shell_star_deny_failures("architect")[],
  shell_star_deny_failures("reviewer")[],

  plan_edit_failures[],
  tester_edit_failures[],

  git_commit_failures("build")[],
  git_commit_failures("implementer")[],
  git_commit_failures("orchestrator")[],

  subagent_order_failures("orchestrator")[],

  (if last_is("explore"; "shell"; "*"; "deny") then empty else "explore: last shell rule must be * deny" end),
  (if last_is("explore"; "edit"; "*"; "deny") then empty else "explore: last edit rule must be * deny" end),
  (if has_rule("explore"; "subagent"; "*"; "deny") then empty else "explore: missing subagent * deny" end),

  (if has_rule("plan"; "subagent"; "*"; "deny") then empty else "plan: missing subagent * deny" end),
  (if has_rule_matching("plan"; "external_directory"; "/\\.opencode/plan/\\*$"; "allow") then empty else "plan: missing external_directory allow for ~/.opencode/plan/*" end),
  (if has_rule_matching("plan"; "edit"; "/\\.opencode/plan/\\*$"; "allow") then empty else "plan: missing edit allow for ~/.opencode/plan/*" end),

  (if has_rule("architect"; "edit"; "*"; "deny") then empty else "architect: missing edit * deny" end),
  (if has_rule("architect"; "subagent"; "*"; "deny") then empty else "architect: missing subagent * deny" end),
  (if has_rule("reviewer"; "edit"; "*"; "deny") then empty else "reviewer: missing edit * deny" end),
  (if has_rule("reviewer"; "subagent"; "*"; "deny") then empty else "reviewer: missing subagent * deny" end),
  (if has_rule("tester"; "subagent"; "*"; "deny") then empty else "tester: missing subagent * deny" end),
  (if has_rule("general"; "subagent"; "*"; "deny") then empty else "general: missing subagent * deny" end),

  (if has_rule("title"; "*"; "*"; "deny") then empty else "title: missing * * deny" end),
  (if has_rule("summary"; "*"; "*"; "deny") then empty else "summary: missing * * deny" end)
] | unique
