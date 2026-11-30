# Détail d'un Deployment (--arg objet Deployment/<nom>.default) : points acquis et conseils
.[] | select(.object == $objet) | .scoring
| "Points acquis : \([.passed[]?.id] | join(", "))\nConseils       : \([.advise[]?.id] | join(", "))"
