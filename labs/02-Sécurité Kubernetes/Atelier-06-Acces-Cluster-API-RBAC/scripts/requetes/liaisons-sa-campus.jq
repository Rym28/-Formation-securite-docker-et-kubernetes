# Toutes les liaisons (namespace ou cluster) qui visent un ServiceAccount du namespace campus
.items[]
| select(.subjects[]? | .kind == "ServiceAccount" and .namespace == "campus")
| "\(.kind) \(.metadata.namespace // "-")/\(.metadata.name) -> \(.roleRef.kind)/\(.roleRef.name)"
