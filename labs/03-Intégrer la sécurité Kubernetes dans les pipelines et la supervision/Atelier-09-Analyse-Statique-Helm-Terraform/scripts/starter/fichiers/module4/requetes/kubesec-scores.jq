# Score Kubesec de chaque Deployment d'un rapport
.[] | select(.object | startswith("Deployment/")) | "\(.score)\t\(.object)"
