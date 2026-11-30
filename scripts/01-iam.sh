#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh; mkdir -p build
trust(){ printf '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Principal":{"Service":"%s"},"Action":"sts:AssumeRole"}]}' "$1"; }
role(){ aws iam create-role --role-name "$1" --assume-role-policy-document "$(trust "$2")" --query Role.Arn --output text; }
attach(){ aws iam attach-role-policy --role-name "$1" --policy-arn "arn:aws:iam::aws:policy/$2"; }

aws iam create-service-linked-role --aws-service-name config.amazonaws.com >/dev/null 2>&1 || echo "Config service-linked role already exists"

role capstone-evaluator-role lambda.amazonaws.com
attach capstone-evaluator-role service-role/AWSLambdaBasicExecutionRole
attach capstone-evaluator-role AWSXRayDaemonWriteAccess

role capstone-consumer-role lambda.amazonaws.com
attach capstone-consumer-role service-role/AWSLambdaKinesisExecutionRole
attach capstone-consumer-role AWSXRayDaemonWriteAccess

role capstone-ssm-automation-role ssm.amazonaws.com
aws iam put-role-policy --role-name capstone-ssm-automation-role --policy-name revoke-public-ingress --policy-document '{"Version":"2012-10-17","Statement":[{"Effect":"Allow","Action":["ec2:DescribeSecurityGroups","ec2:DescribeSecurityGroupRules","ec2:RevokeSecurityGroupIngress"],"Resource":"*"}]}'

role capstone-stepfunctions-role states.amazonaws.com
cat > build/sfn-policy.json <<EOF
{"Version":"2012-10-17","Statement":[
 {"Sid":"InvokeEvaluator","Effect":"Allow","Action":"lambda:InvokeFunction","Resource":["arn:aws:lambda:$R:$ACCT:function:CapstoneEvaluator","arn:aws:lambda:$R:$ACCT:function:CapstoneEvaluator:*"]},
 {"Sid":"StartRemediation","Effect":"Allow","Action":"ssm:StartAutomationExecution","Resource":["arn:aws:ssm:$R::document/AWS-DisablePublicAccessForSecurityGroup","arn:aws:ssm:$R:*:automation-definition/AWS-DisablePublicAccessForSecurityGroup:*","arn:aws:ssm:$R:$ACCT:automation-execution/*"]},
 {"Sid":"ReadRemediation","Effect":"Allow","Action":"ssm:GetAutomationExecution","Resource":"arn:aws:ssm:$R:$ACCT:automation-execution/*"},
 {"Sid":"PassAutomationRole","Effect":"Allow","Action":"iam:PassRole","Resource":"$SSM_ROLE_ARN","Condition":{"StringEquals":{"iam:PassedToService":"ssm.amazonaws.com"}}},
 {"Sid":"Notify","Effect":"Allow","Action":"sns:Publish","Resource":"$TOPIC_ARN"},
 {"Sid":"Tracing","Effect":"Allow","Action":["xray:PutTraceSegments","xray:PutTelemetryRecords","xray:GetSamplingRules","xray:GetSamplingTargets"],"Resource":"*"},
 {"Sid":"Logging","Effect":"Allow","Action":["logs:CreateLogDelivery","logs:GetLogDelivery","logs:UpdateLogDelivery","logs:DeleteLogDelivery","logs:ListLogDeliveries","logs:PutResourcePolicy","logs:DescribeResourcePolicies","logs:DescribeLogGroups"],"Resource":"*"}]}
EOF
aws iam put-role-policy --role-name capstone-stepfunctions-role --policy-name workflow --policy-document file://build/sfn-policy.json

role capstone-events-role events.amazonaws.com
cat > build/events-policy.json <<EOF
{"Version":"2012-10-17","Statement":[
 {"Effect":"Allow","Action":"states:StartExecution","Resource":"$SM_ARN"},
 {"Effect":"Allow","Action":["kinesis:PutRecord","kinesis:PutRecords"],"Resource":"$STREAM_ARN"}]}
EOF
aws iam put-role-policy --role-name capstone-events-role --policy-name targets --policy-document file://build/events-policy.json

echo "Waiting for IAM to propagate..."; sleep 15
