# Résultat de l'audit Gatekeeper : nombre de violations, puis chaque objet fautif (namespace/nom)
.status.totalViolations,
(.status.violations[]? | "\(.namespace)/\(.name)")
