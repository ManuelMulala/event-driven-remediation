#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh; mkdir -p build

aws sns create-topic --name capstone-alerts --output text
aws sns subscribe --topic-arn "$TOPIC_ARN" --protocol email --notification-endpoint "$EMAIL"

DLQ_URL=$(aws sqs create-queue --queue-name capstone-audit-dlq --attributes MessageRetentionPeriod=1209600 --query QueueUrl --output text)
python3 -c 'import json,sys; print(json.dumps({"RedrivePolicy":json.dumps({"deadLetterTargetArn":sys.argv[1],"maxReceiveCount":"5"})}))' "$DLQ_ARN" > build/redrive.json
Q_URL=$(aws sqs create-queue --queue-name capstone-audit-queue --attributes file://build/redrive.json --query QueueUrl --output text)

qpolicy(){ python3 -c '
import json,sys
p={"Version":"2012-10-17","Statement":[{"Sid":"AllowEventBridgeRule","Effect":"Allow","Principal":{"Service":"events.amazonaws.com"},"Action":"sqs:SendMessage","Resource":sys.argv[1],"Condition":{"ArnEquals":{"aws:SourceArn":sys.argv[2]}}}]}
print(json.dumps({"Policy":json.dumps(p)}))' "$1" "$RULE_ARN" > build/qp.json
  aws sqs set-queue-attributes --queue-url "$2" --attributes file://build/qp.json; }
qpolicy "$Q_ARN" "$Q_URL"
qpolicy "$DLQ_ARN" "$DLQ_URL"

aws kinesis create-stream --stream-name capstone-event-stream --shard-count 1
aws kinesis wait stream-exists --stream-name capstone-event-stream
echo "Confirm the SNS subscription email now."
