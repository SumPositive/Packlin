"""Packlinの依頼取得、AIへの問い合わせ、回答受取をつないで配布用に署名する"""
import plistlib
import subprocess
import tempfile
from pathlib import Path
from uuid import uuid4

RESOURCES = Path(__file__).resolve().parents[1] / "docs" / "shortcuts"
PACKLIN = ("com.azukid.AzPackList5", "5C2UYK6F45", "Packlin")
CHATGPT = ("com.openai.chat", "2DC432GLL2", "ChatGPT")
CLAUDE = ("com.anthropic.claude", "Q6L2SF6YDW", "Claude")


def variable(**attachment):
    # ショートカットの入力や直前の出力を文字列として受け渡す
    return {"WFSerializationType": "WFTextTokenString",
            "Value": {"string": "\ufffc", "attachmentsByRange": {"{0, 1}": attachment}}}


def intent(app, identifier, **params):
    bundle, team, name = app
    descriptor = dict(BundleIdentifier=bundle, TeamIdentifier=team,
                      Name=name, AppIntentIdentifier=identifier)
    return {"WFWorkflowActionIdentifier": f"{bundle}.{identifier}",
            "WFWorkflowActionParameters": dict(AppIntentDescriptor=descriptor,
                                               ShowWhenRun=False, **params)}


def workflow(provider):
    # 受付番号はPacklinの両端のアクションだけに渡す
    ticket = variable(Type="ExtensionInput")
    first, second = str(uuid4()).upper(), str(uuid4()).upper()
    get = intent(PACKLIN, "PacklinPromptIntent", ticket=ticket, UUID=first)
    prompt = variable(Type="ActionOutput", OutputUUID=first, OutputName="Prompt")
    if provider == "Claude":
        ask = intent(CLAUDE, "ClaudeAppIntentsExtension", message=prompt, UUID=second)
    elif provider == "ChatGPT App":
        # Apple Intelligenceを使わない端末ではChatGPTアプリのアクションを使う
        ask = intent(CHATGPT, "AskIntent", prompt=prompt, UUID=second)
    elif provider == "ChatGPT":
        # Appleの拡張機能を通じてChatGPTを使う
        ask = {"WFWorkflowActionIdentifier": "is.workflow.actions.askllm",
               "WFWorkflowActionParameters": dict(WFLLMModel="ChatGPT", WFLLMPrompt=prompt,
                                                  WFGenerativeResultType="Text", UUID=second)}
    else:
        raise ValueError(provider)
    answer = variable(Type="ActionOutput", OutputUUID=second, OutputName="Response")
    receive = intent(PACKLIN, "PacklinReplyIntent", ticket=ticket, answer=answer, UUID=str(uuid4()).upper())
    return dict(WFWorkflowActions=[get, ask, receive], WFWorkflowTypes=[], WFWorkflowHasShortcutInputVariables=True,
                WFWorkflowInputContentItemClasses=["WFStringContentItem"],
                WFWorkflowIcon=dict(WFWorkflowIconStartColor=463140863, WFWorkflowIconGlyphNumber=59511),
                WFWorkflowMinimumClientVersion=900, WFWorkflowClientVersion="4034.0.2")


if __name__ == "__main__":
    # 署名に失敗した場合は配布用のファイルを変更しない
    with tempfile.TemporaryDirectory() as directory:
        outputs = []
        for provider in ("Claude", "ChatGPT", "ChatGPT App"):
            raw = Path(directory) / "workflow.shortcut"
            raw.write_bytes(plistlib.dumps(workflow(provider), fmt=plistlib.FMT_BINARY))
            output = raw.with_name(f"Packlin {provider}.shortcut")
            subprocess.run(["/usr/bin/shortcuts", "sign", "--mode", "anyone",
                            "--input", raw, "--output", output], check=True)
            outputs.append(output)
        RESOURCES.mkdir(parents=True, exist_ok=True)
        for output in outputs:
            (RESOURCES / output.name).write_bytes(output.read_bytes())
