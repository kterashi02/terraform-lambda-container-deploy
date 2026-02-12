import slack_sdk


def handler(event, context):
    print('hoge')
    return {
        "statusCode": 200,
        "body": f"slack_sdk version: {slack_sdk.version.__version__}",
    }
