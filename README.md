# Event-Driven Auto-Remediation and Observability System (Week 8 Capstone)

AWS Config detects a security group that allows SSH (port 22) from `0.0.0.0/0`. EventBridge fans the event out to three independent consumers: a Step Functions workflow that removes the rule through Systems Manager Automation, an SQS audit queue, and a Kinesis stream with a Lambda consumer. CloudWatch and X-Ray cover logs, metrics, alarms and traces. Everything is built with the AWS CLI in **eu-west-1**.

The project report is in [REPORT.md](REPORT.md).

## Architecture

```mermaid
flowchart LR
    SG[Security group<br/>SSH 0.0.0.0/0] -->|configuration change| CFG[AWS Config<br/>rule restricted-ssh]
    CFG -->|Config Rules Compliance Change<br/>NON_COMPLIANT| EB{{EventBridge rule<br/>ConfigNonCompliantRule}}

    EB -->|target 1| SFN[Step Functions<br/>CapstoneAutoRemediation]
    EB -->|target 2| SQS[(SQS<br/>capstone-audit-queue)]
    EB -->|target 3| KIN[(Kinesis<br/>capstone-event-stream)]
    EB -.->|failed delivery after retries| DLQ[(SQS DLQ<br/>capstone-audit-dlq)]
    SQS -.->|after 5 receives| DLQ

    KIN --> CON[Lambda<br/>CapstoneStreamConsumer]

    SFN --> EV[Lambda<br/>CapstoneEvaluator]
    EV --> CH{REMEDIATE?}
    CH -->|yes| SSM[SSM Automation<br/>AWS-DisablePublicAccessForSecurityGroup]
    SSM -->|revoke ingress| SG
    SSM --> OK[SNS: remediated]
    CH -->|no| DONE[Succeed]
    SFN -.->|any error: Catch| FAIL[SNS: FAILED → Fail state]

    OK --> SNS[[SNS capstone-alerts<br/>email]]
    FAIL --> SNS
    ALM[CloudWatch alarms] --> SNS
```

**Producers and consumers.** Config produces the event and EventBridge routes it. The three targets don't know about each other. Any of them can fail or be removed without affecting the others. That's what happened during testing: the Step Functions delivery failed while SQS and Kinesis still received their copies (see [REPORT.md](REPORT.md)).

### Components

| Component | Name | Role |
|---|---|---|
| Config recorder | `default` | Records `AWS::EC2::SecurityGroup` only, to keep cost low |
| Config rule | `restricted-ssh` | AWS managed rule `INCOMING_SSH_DISABLED` |
| EventBridge rule | `ConfigNonCompliantRule` | Matches only `restricted-ssh` changes to `NON_COMPLIANT` ([pattern](events/pattern.json)) |
| State machine | `CapstoneAutoRemediation` | Evaluate → Choice → Remediate → Wait/Check loop → Notify ([definition](statemachine/state-machine.json)) |
| Lambda | `CapstoneEvaluator` | Parses the Config event and decides `REMEDIATE` or `SKIP` ([code](lambda/evaluator.py)) |
| Lambda | `CapstoneStreamConsumer` | Reads the Kinesis stream and logs each record ([code](lambda/consumer.py)) |
| SSM document | `AWS-DisablePublicAccessForSecurityGroup` | AWS-owned automation that removes public SSH/RDP ingress |
| SQS | `capstone-audit-queue` | Audit trail of every matched event (redrive to the DLQ after 5 receives) |
| SQS | `capstone-audit-dlq` | DLQ for all 3 EventBridge targets and for the audit queue |
| Kinesis | `capstone-event-stream` | 1 shard, partition key `$.detail.resourceId` |
| SNS | `capstone-alerts` | Email for workflow results and alarms |

### Event pattern

```json
{
  "source": ["aws.config"],
  "detail-type": ["Config Rules Compliance Change"],
  "detail": {
    "messageType": ["ComplianceChangeNotification"],
    "configRuleName": ["restricted-ssh"],
    "newEvaluationResult": { "complianceType": ["NON_COMPLIANT"] }
  }
}
```

The PDF's pattern matches every compliance change for every rule. This one ignores other rules and ignores changes back to `COMPLIANT`, so a fixed group doesn't start the workflow again.

### Step Functions workflow

| State | Type | On error |
|---|---|---|
| `Evaluate` | Lambda invoke, 3 retries with backoff on Lambda service errors | Catch → `NotifyFailure` |
| `NeedsRemediation` | Choice on `$.action` | `SKIP` → `NoActionNeeded` (Succeed) |
| `Remediate` | `aws-sdk:ssm:startAutomationExecution` | Catch → `NotifyFailure` |
| `WaitForRemediation` / `CheckRemediation` | Wait 15 s, then `getAutomationExecution` | Catch → `NotifyFailure` |
| `RemediationFinished` | Choice: `Success` → notify, `Failed`/`Cancelled`/`TimedOut` → failure, otherwise wait again | |
| `NotifySuccess` / `NotifyFailure` | SNS publish | |
| `RemediationFailed` | Fail | |

The whole execution times out after 600 s.

### Error handling

- **EventBridge targets:** each has a retry policy (3 attempts, 1 hour max age) and sends undeliverable events to the DLQ.
- **SQS:** messages move to the DLQ after 5 receives.
- **Kinesis consumer:** the event source mapping retries a batch twice, and a bad record is logged without stopping the batch.
- **Step Functions:** retries for transient Lambda errors, and a `Catch` on every task that leads to a failure email and a `Fail` state.

### Least-privilege IAM

| Role | Can do |
|---|---|
| `capstone-evaluator-role` | Write its own logs and X-Ray traces |
| `capstone-consumer-role` | Read Kinesis, write logs and traces |
| `capstone-stepfunctions-role` | Invoke `CapstoneEvaluator`, start and read this one SSM automation, pass only the SSM role, publish to `capstone-alerts`, write logs and traces |
| `capstone-ssm-automation-role` | Describe security groups and revoke ingress |
| `capstone-events-role` | Start this one state machine and write to this one stream |

The SQS queue policies allow `sqs:SendMessage` only when the source is `ConfigNonCompliantRule`.

### Monitoring

| Alarm | Fires when |
|---|---|
| `CapstoneRemediationFailed` | A workflow execution fails (`AWS/States ExecutionsFailed ≥ 1`) |
| `CapstoneEvaluatorErrors` | The evaluator Lambda errors |
| `CapstoneDLQNotEmpty` | Any message is in the DLQ |

All alarms email `capstone-alerts`. X-Ray tracing is on for both Lambdas and the state machine. The state machine logs every step to `/aws/vendedlogs/states/CapstoneAutoRemediation`.

## Repository layout

```
scripts/       env.sh, 01–07 deploy scripts, 99-teardown.sh
lambda/        evaluator.py, consumer.py
statemachine/  state-machine.json (placeholders filled by 05-statemachine.sh)
events/        pattern.json
docs/screenshots/
```

## Deploy

Requirements: AWS CLI v2 with admin credentials, `python3` and `zip`. Behind a TLS-intercepting proxy, set `AWS_CA_BUNDLE` to your corporate CA bundle.

```bash
for s in 01-iam 02-config 03-messaging 04-lambdas 05-statemachine 06-eventbridge 07-monitoring; do
  bash scripts/$s.sh || { echo "FAILED at $s"; break; }
done
```

Then confirm the SNS subscription email. Only one Config recorder is allowed per region, so `02-config.sh` fails if a recorder with another name already exists.

## Test

```bash
source scripts/env.sh
VPC=$(aws ec2 describe-vpcs --filters Name=is-default,Values=true --query "Vpcs[0].VpcId" --output text)
SG=$(aws ec2 create-security-group --group-name capstone-test-sg --description "Capstone test - open SSH" --vpc-id $VPC --query GroupId --output text)
aws ec2 authorize-security-group-ingress --group-id $SG --protocol tcp --port 22 --cidr 0.0.0.0/0
```

Within about 2–5 minutes, check:
```bash
aws stepfunctions list-executions --state-machine-arn $SM_ARN --query "executions[].[status,startDate]" --output table
aws ec2 describe-security-groups --group-ids $SG --query "SecurityGroups[0].IpPermissions"   # []
```

Config sends an event only when compliance **changes**. To test again on the same group, revoke the rule, wait until Config shows `COMPLIANT`, then open it again.

## Evidence

| # | Screenshot | Shows |
|---|---|---|
| 01 | [config-rule-noncompliant](docs/screenshots/01-config-rule-noncompliant.png) | `restricted-ssh` with the test group Noncompliant |
| 02 | [config-rule-compliant](docs/screenshots/02-config-rule-compliant.png) | The test group Compliant after remediation |
| 03 | [eventbridge-rule-targets](docs/screenshots/03-eventbridge-rule-targets.png) | The rule enabled with 3 targets |
| 03b | [eventbridge-pattern](docs/screenshots/03b-eventbridge-pattern.png) | The narrow event pattern |
| 04 | [sfn-execution-success](docs/screenshots/04-sfn-execution-success.png) | Successful run through `NotifySuccess` |
| 05 | [sfn-execution-failure](docs/screenshots/05-sfn-execution-failure.png) | Failed run: `Remediate` → Catch → `NotifyFailure` → `RemediationFailed` |
| 06 | [sqs-audit-message](docs/screenshots/06-sqs-audit-message.png) | The Config event in the audit queue |
| 07 | [kinesis-consumer-logs](docs/screenshots/07-kinesis-consumer-logs.png) | The Kinesis consumer logging the event |
| 08 | [evaluator-logs](docs/screenshots/08-evaluator-logs.png) | The evaluator deciding `REMEDIATE` |
| 09 | [sg-remediated](docs/screenshots/09-sg-remediated.png) | `capstone-test-sg` with 0 inbound rules |
| 10 | [xray-trace-map](docs/screenshots/10-xray-trace-map.png) | Trace map: Step Functions → Lambda, SSM, SNS, and Kinesis consumer |
| 11 | [alarm-history](docs/screenshots/11-alarm-history.png) | `CapstoneRemediationFailed` going to ALARM and back, with SNS actions |
| 12 | [sns-emails](docs/screenshots/12-sns-emails.png) | Remediated, FAILED, ALARM and OK emails |
| 13 | [dlq-message-body](docs/screenshots/13-dlq-message-body.png) | The undelivered Step Functions copy in the DLQ |
| 13b | [dlq-message-details](docs/screenshots/13b-dlq-message-details.png) | DLQ message sent at 15:59 |
| 14 | [dlq-alarm](docs/screenshots/14-dlq-alarm.png) | `CapstoneDLQNotEmpty` in alarm |

## Teardown

```bash
bash scripts/99-teardown.sh
```
