# Print the catalog of the specs in `specs/` as JSON.
# Usage: catalog <specs directory>
set -euo pipefail
dir=${1:-specs}
for spec in "$dir"/*.usage.kdl; do
  file=$(basename "$spec")
  source=$(sed -n '1s|^// ||p' "$spec")
  usage generate json --file "$spec" |
    jq --arg file "$file" --arg source "$source" '{
      name: ($file | rtrimstr(".usage.kdl")),
      bin,
      about: (.about // null),
      version: (.version // null),
      url: ("https://kiaragrouwstra.github.io/usage-store/specs/" + $file),
      source: $source
    }'
done | jq --slurp '{
  "$schema": "https://kiaragrouwstra.github.io/usage-store/catalog.schema.json",
  version: 1,
  specs: sort_by(.name)
}'
