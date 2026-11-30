#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh; mkdir -p build
(cd lambda && zip -q ../build/evaluator.zip evaluator.py && zip -q ../build/consumer.zip consumer.py)

aws lambda create-function --function-name CapstoneEvaluator --runtime python3.12 \
  --handler evaluator.lambda_handler --role arn:aws:iam::$ACCT:role/capstone-evaluator-role \
  --zip-file fileb://build/evaluator.zip --timeout 10 --tracing-config Mode=Active --query FunctionArn --output text

aws lambda create-function --function-name CapstoneStreamConsumer --runtime python3.12 \
  --handler consumer.lambda_handler --role arn:aws:iam::$ACCT:role/capstone-consumer-role \
  --zip-file fileb://build/consumer.zip --timeout 30 --tracing-config Mode=Active --query FunctionArn --output text

aws lambda wait function-active-v2 --function-name CapstoneStreamConsumer
aws lambda create-event-source-mapping --function-name CapstoneStreamConsumer \
  --event-source-arn "$STREAM_ARN" --starting-position LATEST --batch-size 10 \
  --maximum-retry-attempts 2 --query UUID --output text
