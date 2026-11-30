# Week 8 Capstone Report: Event-Driven Auto-Remediation

**Author:** Emmanuel Mulala · **Region:** eu-west-1 · **Repo:** https://github.com/ManuelMulala/event-driven-remediation

## 1. Design

AWS Config watches security groups with the managed rule `INCOMING_SSH_DISABLED` (`restricted-ssh`). When a group changes to `NON_COMPLIANT`, Config emits a *Config Rules Compliance Change* event. The EventBridge rule `ConfigNonCompliantRule` matches only that rule and only `NON_COMPLIANT`, and sends the event to three targets in parallel:

1. **Step Functions** (`CapstoneAutoRemediation`): a Lambda evaluates the event, SSM Automation `AWS-DisablePublicAccessForSecurityGroup` removes the public rule, the workflow polls until SSM finishes, and SNS emails the result.
2. **SQS** (`capstone-audit-queue`): an audit trail that can be read later.
3. **Kinesis** (`capstone-event-stream`): a stream read by the Lambda `CapstoneStreamConsumer`.

The targets are independent. EventBridge retries each one up to 3 times and sends anything it can't deliver to a shared DLQ. Each role can only touch the resources it needs.

**Changes from the PDF.** The PDF's state machine used an `automation-definition` ARN as a task resource, which Step Functions can't run, so I used the `aws-sdk:ssm:startAutomationExecution` integration with a wait-and-check loop. I also added `Retry`, `Catch` and a failure path, narrowed the event pattern, and added the permissions EventBridge needs for SQS and Kinesis. The PDF's `HighCPUAlarm` had no instance and pointed to a topic that was never created, so I replaced it with alarms on failed executions, Lambda errors and the DLQ. Config records only security groups, and the Lambdas run Python 3.12 instead of the deprecated 3.9.

## 2. Test timeline

All times are EAT (UTC+3), from the CLI output, alarm history and screenshots.

| Time | Event |
|---|---|
| 15:45:56 | `capstone-test-sg` created with SSH open. Config marks it `NON_COMPLIANT`. |
| 15:59:56 | After a revoke and re-open, Config sends a new `NON_COMPLIANT` event. The rule matches it once and makes 3 deliveries. |
| 15:59–16:00 | **SQS** receives the event. **Kinesis** receives it and the consumer logs it at 16:00:01. The **Step Functions** delivery fails because the state machine doesn't exist yet, so EventBridge puts it in the **DLQ**. |
| 16:02:23 | `CapstoneDLQNotEmpty` goes to ALARM. |
| 16:09:08 | State machine created. |
| 17:18:12 | Execution 1: Evaluate → Remediate fails with `Ssm.AccessDeniedException` → NotifyFailure → Fail. |
| 17:19:43 | `CapstoneRemediationFailed` ALARM, email sent. OK at 17:25:43. |
| 17:28:24 | Execution 2 fails with a second `AccessDeniedException`. ALARM at 17:29:43. |
| 17:35:06 | Execution 3 **SUCCEEDED**. SSM automation starts at 17:35:07 and reports `Success`. |
| 17:35 | "[capstone] Security group remediated" email. The group has 0 inbound rules. Alarm OK at 17:35:43. |
| 17:37 | Config marks the group `COMPLIANT`. No new execution starts, because the pattern ignores `COMPLIANT`. |

## 3. Problems found and how they were fixed

**The fan-out showed it was loosely coupled.** My deploy loop stopped before the state machine was created, because the script for it was missing. EventBridge accepted the target anyway, since it doesn't check that a target exists. When the first event arrived, SQS and Kinesis still got their copies. Only the workflow copy failed, and the DLQ caught it, so nothing was lost.

**The IAM permissions needed two fixes.** I first scoped `ssm:StartAutomationExecution` to the `automation-definition` ARN only. SSM also authorizes the call against the **document** ARN (`arn:aws:ssm:eu-west-1::document/...`, with an empty account field because AWS owns it), and then against the **automation-execution** ARN it creates. Each missing ARN produced one failed run. The `Catch` sent each failure to `NotifyFailure`, and the alarm fired and emailed both times. After adding the 3 ARNs, the next run succeeded. The policy stays scoped to one document, not `*`.

**The zsh shell cut ARNs short.** In `env.sh`, values such as `$ACCT:stateMachine` were read by zsh as `$ACCT` plus a `:s` modifier, so `$SM_ARN` broke in the terminal. The scripts run in bash and weren't affected. Writing `${ACCT}:` fixed it.

## 4. Limitations

- **Config sends events only when compliance changes.** Groups that were already non-compliant before the rule existed, such as the 4 unused `launch-wizard-*` groups, aren't fixed until they change again. A scheduled job that reads current `NON_COMPLIANT` results would close that gap.
- **Detection isn't instant.** Config needed about 2–5 minutes to evaluate a change during testing. During that time the port is open.
- **Auto-remediation can break things.** This setup removes public SSH from every group in the region. In production I would exclude tagged groups, or require approval for groups that are attached to running instances.
- **The workflow can run twice.** A second matching event for the same group would start another execution. Revoking an ingress rule that is already gone does no harm, but a production version should skip duplicates.

## 5. Lessons learned

- Check each script exists and succeeds before moving to the next one. `set -e` in each script didn't help because the file itself was missing.
- A DLQ and retry policy on every target costs almost nothing, and it was the reason no event was lost here.
- Least privilege needs testing. AWS checks some actions against several resource types, and the error message names the exact ARN to add.
- Narrow event patterns stop the remediation from re-running when the resource becomes compliant again.
- Real failures make good evidence. Both failed runs exercised the `Catch`, the failure email and the alarm without staging a test.
