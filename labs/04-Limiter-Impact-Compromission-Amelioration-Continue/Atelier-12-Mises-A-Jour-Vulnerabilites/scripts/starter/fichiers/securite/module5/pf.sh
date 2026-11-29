#!/usr/bin/env bash
# (Re)lance le port-forward vers le frontend campus en arrière-plan
pkill -f "port-forward -n campus svc/campus-frontend" 2>/dev/null
nohup kubectl port-forward -n campus svc/campus-frontend 8080:8080 >/tmp/module5/pf.log 2>&1 &
sleep 3
curl -s -o /dev/null -w "Frontend : HTTP %{http_code}\n" http://localhost:8080/
