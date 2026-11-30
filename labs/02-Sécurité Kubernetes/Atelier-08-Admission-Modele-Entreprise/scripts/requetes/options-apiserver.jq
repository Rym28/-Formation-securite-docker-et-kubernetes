# Options de lancement de l'API server qui correspondent au motif passé par --arg motif
.spec.containers[0].command[]
| select(test($motif))
