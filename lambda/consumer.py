import base64
import json
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)

def lambda_handler(event, context):
    for record in event["Records"]:
        seq = record["kinesis"]["sequenceNumber"]
        try:
            data = json.loads(base64.b64decode(record["kinesis"]["data"]))
            detail = data.get("detail", {})
            logger.info(json.dumps({
                "msg": "stream record",
                "sequence": seq,
                "rule": detail.get("configRuleName"),
                "resourceId": detail.get("resourceId"),
                "compliance": detail.get("newEvaluationResult", {}).get("complianceType"),
            }))
        except (ValueError, KeyError) as err:
            logger.error(json.dumps({"msg": "bad record", "sequence": seq, "error": str(err)}))
    return {"processed": len(event["Records"])}
