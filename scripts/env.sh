export AWS_REGION=eu-west-1 AWS_DEFAULT_REGION=eu-west-1 AWS_PAGER=""
export R=eu-west-1 ACCT=586481704498
export EMAIL=emmanuel.mulala@student.moringaschool.com
export BUCKET=capstone-config-$ACCT-$R
export RULE_NAME=ConfigNonCompliantRule
export RULE_ARN=arn:aws:events:${R}:${ACCT}:rule/$RULE_NAME
export SM_NAME=CapstoneAutoRemediation
export SM_ARN=arn:aws:states:${R}:${ACCT}:stateMachine:$SM_NAME
export TOPIC_ARN=arn:aws:sns:${R}:${ACCT}:capstone-alerts
export Q_ARN=arn:aws:sqs:${R}:${ACCT}:capstone-audit-queue
export DLQ_ARN=arn:aws:sqs:${R}:${ACCT}:capstone-audit-dlq
export STREAM_ARN=arn:aws:kinesis:${R}:${ACCT}:stream/capstone-event-stream
export SSM_ROLE_ARN=arn:aws:iam::${ACCT}:role/capstone-ssm-automation-role
export SFN_ROLE_ARN=arn:aws:iam::${ACCT}:role/capstone-stepfunctions-role
export EVENTS_ROLE_ARN=arn:aws:iam::${ACCT}:role/capstone-events-role
export SG=sg-00b467df7d3e59dc1
