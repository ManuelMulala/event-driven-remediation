#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh; mkdir -p build
sed -e "s/__REGION__/$R/g" -e "s/__ACCT__/$ACCT/g" statemachine/state-machine.json > build/state-machine.json
python3 -m json.tool build/state-machine.json > /dev/null && echo "definition JSON ok"
LG=/aws/vendedlogs/states/$SM_NAME
aws logs create-log-group --log-group-name $LG 2>/dev/null || echo "log group exists"
aws logs put-retention-policy --log-group-name $LG --retention-in-days 7
aws stepfunctions create-state-machine --name $SM_NAME \
  --definition file://build/state-machine.json --role-arn "$SFN_ROLE_ARN" \
  --tracing-configuration enabled=true \
  --logging-configuration "{\"level\":\"ALL\",\"includeExecutionData\":true,\"destinations\":[{\"cloudWatchLogsLogGroup\":{\"logGroupArn\":\"arn:aws:logs:$R:$ACCT:log-group:$LG:*\"}}]}" \
  --query stateMachineArn --output text
