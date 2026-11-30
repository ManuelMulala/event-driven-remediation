#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh
common=(--evaluation-periods 1 --threshold 1 --comparison-operator GreaterThanOrEqualToThreshold
        --treat-missing-data notBreaching --alarm-actions "$TOPIC_ARN" --ok-actions "$TOPIC_ARN")
aws cloudwatch put-metric-alarm --alarm-name CapstoneRemediationFailed --namespace AWS/States \
  --metric-name ExecutionsFailed --dimensions Name=StateMachineArn,Value=$SM_ARN --statistic Sum --period 60 "${common[@]}"
aws cloudwatch put-metric-alarm --alarm-name CapstoneEvaluatorErrors --namespace AWS/Lambda \
  --metric-name Errors --dimensions Name=FunctionName,Value=CapstoneEvaluator --statistic Sum --period 60 "${common[@]}"
aws cloudwatch put-metric-alarm --alarm-name CapstoneDLQNotEmpty --namespace AWS/SQS \
  --metric-name ApproximateNumberOfMessagesVisible --dimensions Name=QueueName,Value=capstone-audit-dlq --statistic Maximum --period 300 "${common[@]}"
aws cloudwatch describe-alarms --alarm-name-prefix Capstone --query "MetricAlarms[].[AlarmName,StateValue]" --output table
