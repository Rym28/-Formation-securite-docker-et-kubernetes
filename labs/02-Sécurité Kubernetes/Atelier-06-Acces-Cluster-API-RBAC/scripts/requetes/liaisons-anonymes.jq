# Liaisons RBAC qui donnent des droits aux utilisateurs non authentifiés
.items[]
| select(.subjects[]? | .name == "system:anonymous" or .name == "system:unauthenticated")
| "\(.kind) \(.metadata.name) -> \(.roleRef.name)"
