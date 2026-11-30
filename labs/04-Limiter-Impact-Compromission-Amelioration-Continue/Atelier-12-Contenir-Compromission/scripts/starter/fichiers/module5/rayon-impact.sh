# Ce qu'un attaquant peut faire depuis un pod campus-backend compromis (tests inoffensifs).
# Exécuté DANS le pod backend : envoyé sur l'entrée standard de « kubectl exec -i … -- bash -s ».
echo "Identité              : $(id)"
if [ -d /var/run/secrets/kubernetes.io/serviceaccount ]; then t=PRÉSENT; else t=absent; fi
echo "Token ServiceAccount  : $t"
if touch /app/.test-ecriture 2>/dev/null; then w=POSSIBLE; rm -f /app/.test-ecriture; else w=refusée; fi
echo "Écriture dans /app    : $w"
echo "Mots de passe en env  : $(env | grep -c PASSWORD)"
echo "Connexions TCP sortantes :"
for cible in campus-postgres:5432 campus-frontend:8080 web.autre-equipe:8080 kubernetes.default:443 example.com:80; do
  if timeout 3 bash -c "</dev/tcp/${cible%:*}/${cible#*:}" 2>/dev/null; then r=OUVERT; else r=BLOQUÉ; fi
  printf "   %-26s %s\n" "$cible" "$r"
done
