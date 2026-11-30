#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."; source scripts/env.sh; mkdir -p build

aws s3api create-bucket --bucket "$BUCKET" --create-bucket-configuration LocationConstraint=$R
aws s3api put-public-access-block --bucket "$BUCKET" --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
cat > build/bucket-policy.json <<EOF
{"Version":"2012-10-17","Statement":[
 {"Sid":"ConfigAclCheck","Effect":"Allow","Principal":{"Service":"config.amazonaws.com"},"Action":["s3:GetBucketAcl","s3:ListBucket"],"Resource":"arn:aws:s3:::$BUCKET","Condition":{"StringEquals":{"AWS:SourceAccount":"$ACCT"}}},
 {"Sid":"ConfigDelivery","Effect":"Allow","Principal":{"Service":"config.amazonaws.com"},"Action":"s3:PutObject","Resource":"arn:aws:s3:::$BUCKET/AWSLogs/$ACCT/Config/*","Condition":{"StringEquals":{"s3:x-amz-acl":"bucket-owner-full-control","AWS:SourceAccount":"$ACCT"}}}]}
EOF
aws s3api put-bucket-policy --bucket "$BUCKET" --policy file://build/bucket-policy.json

aws configservice put-configuration-recorder \
  --configuration-recorder "{\"name\":\"default\",\"roleARN\":\"arn:aws:iam::$ACCT:role/aws-service-role/config.amazonaws.com/AWSServiceRoleForConfig\"}" \
  --recording-group '{"allSupported":false,"includeGlobalResourceTypes":false,"resourceTypes":["AWS::EC2::SecurityGroup"]}'
aws configservice put-delivery-channel --delivery-channel "{\"name\":\"default\",\"s3BucketName\":\"$BUCKET\"}"
aws configservice start-configuration-recorder --configuration-recorder-name default

aws configservice put-config-rule --config-rule '{
  "ConfigRuleName": "restricted-ssh",
  "Description": "Security groups must not allow SSH (22) from 0.0.0.0/0",
  "Scope": {"ComplianceResourceTypes": ["AWS::EC2::SecurityGroup"]},
  "Source": {"Owner": "AWS", "SourceIdentifier": "INCOMING_SSH_DISABLED"}
}'
aws configservice describe-configuration-recorder-status --query "ConfigurationRecordersStatus[].[name,recording]" --output text
