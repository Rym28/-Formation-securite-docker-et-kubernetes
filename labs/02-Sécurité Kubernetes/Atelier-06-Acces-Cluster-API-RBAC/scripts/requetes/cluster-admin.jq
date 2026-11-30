# Qui détient cluster-admin, et par quelle liaison ?
.items[]
| select(.roleRef.name == "cluster-admin")
| "\(.metadata.name): \([.subjects[]? | "\(.kind)/\(.name)"] | join(", "))"
