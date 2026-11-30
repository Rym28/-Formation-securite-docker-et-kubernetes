# Résume un rapport JSON de Trivy : nombre de CVE par classe (os-pkgs, lang-pkgs) et par sévérité
[.Results[] | {classe: .Class, sev: (.Vulnerabilities // [])[].Severity}]
| group_by(.classe)
| map("\(.[0].classe) : " + (group_by(.sev) | map("\(.[0].sev)=\(length)") | join(" ")))
| .[]
