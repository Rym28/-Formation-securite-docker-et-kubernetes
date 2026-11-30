# Résumé d'un rapport Checkov (-o json) : totaux, puis nombre d'échecs par règle
(if type == "array" then .[] else . end)
| "Passed checks: \(.summary.passed // 0), Failed checks: \(.summary.failed // 0), Skipped checks: \(.summary.skipped // 0)",
  ([.results.failed_checks[]?.check_id] | group_by(.) | map("\(length)\t\(.[0])") | .[])
