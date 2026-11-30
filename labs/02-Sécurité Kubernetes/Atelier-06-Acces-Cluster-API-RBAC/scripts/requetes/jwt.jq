# Décode la partie centrale d'un jeton JWT (base64url) : à qui appartient-il, quand expire-t-il ?
split(".")[1]
| gsub("-"; "+") | gsub("_"; "/")
| . + ("=" * ((4 - (length % 4)) % 4))
| @base64d | fromjson
| {sub, pod: ."kubernetes.io".pod.name, expire: (.exp | todate)}
