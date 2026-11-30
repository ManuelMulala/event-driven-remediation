#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh; mkdir -p build
aws events put-rule --name $RULE_NAME --event-pattern file://events/pattern.json \
  --description "Fan out restricted-ssh NON_COMPLIANT events to Step Functions, SQS and Kinesis"
cat > build/targets.json <<EOF
[
 {"Id":"remediation-workflow","Arn":"$SM_ARN","RoleArn":"$EVENTS_ROLE_ARN",
  "RetryPolicy":{"MaximumRetryAttempts":3,"MaximumEventAgeInSeconds":3600},"DeadLetterConfig":{"Arn":"$DLQ_ARN"}},
 {"Id":"audit-queue","Arn":"$Q_ARN",
  "RetryPolicy":{"MaximumRetryAttempts":3,"MaximumEventAgeInSeconds":3600},"DeadLetterConfig":{"Arn":"$DLQ_ARN"}},
 {"Id":"event-stream","Arn":"$STREAM_ARN","RoleArn":"$EVENTS_ROLE_ARN",
  "KinesisParameters":{"PartitionKeyPath":"\$.detail.resourceId"},
  "RetryPolicy":{"MaximumRetryAttempts":3,"MaximumEventAgeInSeconds":3600},"DeadLetterConfig":{"Arn":"$DLQ_ARN"}}
]
EOF
aws events put-targets --rule $RULE_NAME --targets file://build/targets.json
aws events list-targets-by-rule --rule $RULE_NAME --query "Targets[].[Id,Arn]" --output table
