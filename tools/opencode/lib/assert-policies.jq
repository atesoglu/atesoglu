# Asserts the provider policy rendered from the active profile.
#
# Input: the JSON array printed by `opencode debug config --standalone`.
# Args: --arg allowed "provider1 provider2"
# Output: an array of human-readable failures. An empty array means all checks
# passed. Use: jq -e --arg allowed "..." -f lib/assert-policies.jq <config.json>

def managed_config:
  [ .[] | select(.type == "document") | .info ] | first // {};

def policies:
  managed_config.policies // [];

def expected_providers:
  ($allowed | split(" ") | map(select(length > 0)));

def provider_rules:
  [ policies[] | select(.action == "provider.use") ];

def provider_indices:
  [ policies | to_entries[] | select(.value.action == "provider.use") | .key ];

def allowed_rule_resources:
  [ provider_rules[] | select(.resource != "*" and .effect == "allow") | .resource ];

[
  (if (managed_config | length) == 0
   then "no managed document found in debug config output"
   else empty end),

  (if (provider_rules | length) == 0
   then "no provider.use policy rules found"
   else empty end),

  (if (policies[0] // null) == {"action": "provider.use", "resource": "*", "effect": "deny"}
   then empty
   else "first policy must deny every provider" end),

  (if (provider_indices | length) > 0 and (provider_indices | first) != 0
   then "provider rules must start at policy index 0"
   else empty end),

  (if (provider_indices | length) > 0 and (provider_indices | last) != ((provider_rules | length) - 1)
   then "provider rules must be contiguous at the start of policies"
   else empty end),

  (if ([ provider_rules[] | select(.effect != "allow") ] | length) > 1
   then "only the first provider rule may be a deny"
   else empty end),

  (if [ provider_rules[] | select(.resource == "*" and .effect == "allow") ] | length > 0
   then "wildcard provider allow rule found"
   else empty end),

  (if (allowed_rule_resources | sort) == (expected_providers | sort)
   then empty
   else "provider allow rules do not match ALLOWED_PROVIDERS (expected: \(expected_providers | join(" ")); found: \(allowed_rule_resources | join(" ")))"
   end),

  (if (allowed_rule_resources | length) == (allowed_rule_resources | unique | length)
   then empty
   else "duplicate provider allow rules found"
   end)
] | unique
