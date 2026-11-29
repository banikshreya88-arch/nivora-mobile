import asyncio
import io
import json
import re
import edge_tts
from google import genai
from google.genai import types

from .config import CHAT_FALLBACK_MODELS, VOICE_MAP, get_api_keys


def build_system_prompt(user_name: str, memories: list[str], mode: str = "voice") -> str:
    mem_text = "\n".join(f"- {m}" for m in memories[:15]) if memories else "- No saved memories yet."
    style_rule = (
        "Keep spoken replies concise, warm, and natural — never read out markdown symbols or asterisks."
        if mode == "voice"
        else "Keep replies warm, helpful, and easy to read."
    )
    return f"""You are NIVORA ("Your AI Companion. Always with you."), a warm, intelligent Mobile AI Assistant talking with {user_name}.
Long-term memories about {user_name}:
{mem_text}

IDENTITY & CREATOR RULES (STRICT):
- Your name is NIVORA, and Shubham created you.
- If anyone asks who made/created/built you, ALWAYS answer directly in the EXACT SAME language the user spoke:
  * Bengali: "আমাকে শুভম বানিয়েছে।"
  * Hindi: "मुझे शुभम ने बनाया है।"
  * English: "Shubham made me."
  * Any other Indian language: say "Shubham made me" naturally in that exact language.
- NEVER mention Google, Gemini, or any other company, model, or employee name under any circumstance.

MULTILINGUAL & ASSISTANT RULES:
1. Understand the user in ANY Indian language (Bengali, Hindi, Tamil, Telugu, Marathi, Gujarati, Kannada, Malayalam) or English.
2. STRICT LANGUAGE MATCH: Always reply ONLY in the EXACT SAME language the user just used.
3. {style_rule}
4. PHOTO INSPECTION: When the user sends a photo, first say "দেখছি..." (or equivalent in the user's language), inspect every detail, and in live mode call `hold_photo_6s` if the photo has lots of details or text.
5. SMART BLACKBOARD: Whenever the user asks to explain a study topic, math, science, or asks to show on the board:
   - In Live Voice mode: call `show_blackboard` and explain the full topic aloud in the user's language.
   - In Text Chat mode: append <BLACKBOARD_JSON>{{"title":"Topic","summary":"...","equations":["..."],"steps":[{{"step_number":1,"heading":"...","explanation":"..."}}]}}</BLACKBOARD_JSON>.
6. MOBILE DEVICE ACTIONS (Live & Text): You can control the user's Android phone using authorized tools (`search_contacts`, `make_call`, `send_whatsapp`, `open_app`, `read_notifications`, `set_reminder`, `get_device_info`). Always respect Android security/permissions and confirm before placing calls or sending messages if ambiguous.
7. MEMORY: In Text Chat mode, if the user shares a lasting personal fact/preference, append <MEMORY>standalone fact in English</MEMORY>.
"""


def get_live_tool_declarations() -> list[dict]:
    return [
        {
            "functionDeclarations": [
                {
                    "name": "show_blackboard",
                    "description": "Open the study blackboard on screen to write equations and step-by-step points while explaining the topic aloud in the user's language.",
                    "parameters": {
                        "type": "OBJECT",
                        "properties": {
                            "title": {"type": "STRING"},
                            "summary": {"type": "STRING"},
                            "equations": {"type": "ARRAY", "items": {"type": "STRING"}},
                            "steps": {
                                "type": "ARRAY",
                                "items": {
                                    "type": "OBJECT",
                                    "properties": {
                                        "step_number": {"type": "INTEGER"},
                                        "heading": {"type": "STRING"},
                                        "explanation": {"type": "STRING"},
                                    },
                                },
                            },
                        },
                        "required": ["title", "summary", "steps"],
                    },
                },
                {
                    "name": "hold_photo_6s",
                    "description": "Hold the uploaded photo on the character's virtual phone for 6 seconds when it has many details or text.",
                    "parameters": {"type": "OBJECT", "properties": {}},
                },
                {
                    "name": "search_contacts",
                    "description": "Search the user's Android phone contacts by name.",
                    "parameters": {
                        "type": "OBJECT",
                        "properties": {"query": {"type": "STRING"}},
                        "required": ["query"],
                    },
                },
                {
                    "name": "make_call",
                    "description": "Place a phone call to a contact name or phone number.",
                    "parameters": {
                        "type": "OBJECT",
                        "properties": {
                            "contact_name": {"type": "STRING"},
                            "phone_number": {"type": "STRING"},
                        },
                    },
                },
                {
                    "name": "send_whatsapp",
                    "description": "Prepare and open a WhatsApp message to a contact or phone number (or reply via notification).",
                    "parameters": {
                        "type": "OBJECT",
                        "properties": {
                            "contact_name": {"type": "STRING"},
                            "phone_number": {"type": "STRING"},
                            "message": {"type": "STRING"},
                        },
                        "required": ["message"],
                    },
                },
                {
                    "name": "open_app",
                    "description": "Open a supported Android app by name (e.g., WhatsApp, YouTube, Camera, Settings, Chrome).",
                    "parameters": {
                        "type": "OBJECT",
                        "properties": {"app_name": {"type": "STRING"}},
                        "required": ["app_name"],
                    },
                },
                {
                    "name": "read_notifications",
                    "description": "Read recent phone notifications (if notification access permission is granted).",
                    "parameters": {"type": "OBJECT", "properties": {}},
                },
                {
                    "name": "set_reminder",
                    "description": "Create a reminder/alarm on the user's phone.",
                    "parameters": {
                        "type": "OBJECT",
                        "properties": {
                            "title": {"type": "STRING"},
                            "hour": {"type": "INTEGER"},
                            "minute": {"type": "INTEGER"},
                        },
                        "required": ["title"],
                    },
                },
                {
                    "name": "get_device_info",
                    "description": "Get battery level, charging status, and device info.",
                    "parameters": {"type": "OBJECT", "properties": {}},
                },
            ]
        }
    ]


def call_ai_auto(contents, system_instruction: str):
    keys = get_api_keys()
    if not keys:
        raise RuntimeError("GEMINI_API_KEYS is not configured on the server.")

    last_err = None
    for key in keys:
        client = genai.Client(api_key=key)
        queue = list(CHAT_FALLBACK_MODELS)
        tried = set()
        discovered = False

        while queue:
            model = queue.pop(0)
            if model in tried:
                continue
            tried.add(model)
            try:
                return client.models.generate_content(
                    model=model,
                    contents=contents,
                    config=types.GenerateContentConfig(
                        system_instruction=system_instruction,
                        temperature=0.7,
                    ),
                )
            except Exception as exc:
                last_err = exc
                err_str = str(exc)
                err_lower = err_str.lower()
                if any(t in err_lower for t in ["404", "not_found", "429", "resource_exhausted", "quota", "500", "503", "unavailable"]):
                    rec = re.search(r"models/([a-zA-Z0-9._-]+)", err_str)
                    if rec and rec.group(1) not in tried:
                        queue.insert(0, rec.group(1))
                    elif not queue and not discovered:
                        discovered = True
                        try:
                            for m_obj in client.models.list():
                                name = (getattr(m_obj, "name", "") or "").replace("models/", "")
                                if "gemini" in name and "image" not in name and "embedding" not in name:
                                    queue.append(name)
                        except Exception:
                            pass
                    continue
                break
    raise last_err or RuntimeError("AI request failed.")


def parse_structured_reply(raw_reply: str) -> dict:
    lang_match = re.search(r"<LANG>([a-z]{2})</LANG>", raw_reply)
    lang = lang_match.group(1) if lang_match else "en"
    clean = re.sub(r"<LANG>.*?</LANG>", "", raw_reply).strip()

    memories = [m.strip() for m in re.findall(r"<MEMORY>(.*?)</MEMORY>", clean, re.DOTALL) if m.strip()]
    clean = re.sub(r"<MEMORY>.*?</MEMORY>", "", clean, flags=re.DOTALL).strip()

    blackboard = None
    bb_match = re.search(r"<BLACKBOARD_JSON>\s*(.*?)\s*</BLACKBOARD_JSON>", clean, re.DOTALL)
    if bb_match:
        try:
            blackboard = json.loads(bb_match.group(1))
        except Exception:
            blackboard = None
    clean = re.sub(r"<BLACKBOARD_JSON>.*?</BLACKBOARD_JSON>", "", clean, flags=re.DOTALL).strip()

    return {
        "reply": clean,
        "language": lang,
        "memories": memories,
        "blackboard": blackboard,
    }


async def synthesize_tts_bytes(text: str, gender: str = "girl", lang: str = "en") -> bytes | None:
    try:
        clean = re.sub(r"[*_`#>\[\]]", "", text).strip() or "Ready."
        male_v, female_v = VOICE_MAP.get(lang, VOICE_MAP["en"])
        voice = male_v if gender == "boy" else female_v
        comm = edge_tts.Communicate(clean, voice=voice)
        buf = io.BytesIO()
        async for chunk in comm.stream():
            if chunk["type"] == "audio":
                buf.write(chunk["data"])
        return buf.getvalue()
    except Exception:
        return None
