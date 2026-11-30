import json
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)

def lambda_handler(event, context):
    logger.info(json.dumps({"msg": "event received", "event": event}))
    try:
        detail = event["detail"]
        group_id = detail["resourceId"]
        resource_type = detail["resourceType"]
        rule = detail["configRuleName"]
        compliance = detail["newEvaluationResult"]["complianceType"]
    except (KeyError, TypeError) as err:
        logger.error(json.dumps({"msg": "malformed Config event", "missing": str(err)}))
        raise ValueError(f"Malformed Config event, missing {err}")

    remediate = compliance == "NON_COMPLIANT" and resource_type == "AWS::EC2::SecurityGroup"
    result = {
        "groupId": group_id,
        "rule": rule,
        "compliance": compliance,
        "action": "REMEDIATE" if remediate else "SKIP",
    }
    logger.info(json.dumps({"msg": "evaluation", **result}))
    return result
