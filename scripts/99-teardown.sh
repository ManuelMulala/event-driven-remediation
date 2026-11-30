#!/bin/bash
# Removes everything the 01-07 scripts and the test created. Errors are shown but don't stop the script.
cd "$(dirname "$0")/.."; source scripts/env.sh

aws events remove-targets --rule $RULE_NAME --ids remediation-workflow audit-queue event-stream
aws events delete-rule --name $RULE_NAME
aws stepfunctions delete-state-machine --state-machine-arn $SM_ARN
for u in $(aws lambda list-event-source-mappings --function-name CapstoneStreamConsumer --query "EventSourceMappings[].UUID" --output text); do
  aws lambda delete-event-source-mapping --uuid $u
done
aws lambda delete-function --function-name CapstoneEvaluator
aws lambda delete-function --function-name CapstoneStreamConsumer
aws kinesis delete-stream --stream-name capstone-event-stream
for q in capstone-audit-queue capstone-audit-dlq; do
  aws sqs delete-queue --queue-url "$(aws sqs get-queue-url --queue-name $q --query QueueUrl --output text)"
done
aws sns delete-topic --topic-arn $TOPIC_ARN
aws cloudwatch delete-alarms --alarm-names CapstoneRemediationFailed CapstoneEvaluatorErrors CapstoneDLQNotEmpty

aws configservice stop-configuration-recorder --configuration-recorder-name default
aws configservice delete-config-rule --config-rule-name restricted-ssh
aws configservice delete-delivery-channel --delivery-channel-name default
aws configservice delete-configuration-recorder --configuration-recorder-name default
aws s3 rm "s3://$BUCKET" --recursive && aws s3api delete-bucket --bucket "$BUCKET"

[ -n "${SG:-}" ] && aws ec2 delete-security-group --group-id $SG

for r in capstone-evaluator-role capstone-consumer-role capstone-ssm-automation-role capstone-stepfunctions-role capstone-events-role; do
  for p in $(aws iam list-attached-role-policies --role-name $r --query "AttachedPolicies[].PolicyArn" --output text); do
    aws iam detach-role-policy --role-name $r --policy-arn $p
  done
  for p in $(aws iam list-role-policies --role-name $r --query PolicyNames --output text); do
    aws iam delete-role-policy --role-name $r --policy-name $p
  done
  aws iam delete-role --role-name $r
done

for g in /aws/lambda/CapstoneEvaluator /aws/lambda/CapstoneStreamConsumer /aws/vendedlogs/states/$SM_NAME; do
  aws logs delete-log-group --log-group-name $g
done
echo "Teardown done"
