import asyncio
import json
import websockets
from fastapi import WebSocket, WebSocketDisconnect

from .ai_brain import build_system_prompt, get_live_tool_declarations
from .config import LIVE_FALLBACK_MODELS, get_api_keys
from .db import Memory, SessionLocal, User


async def handle_live_websocket(client_ws: WebSocket, user_id: str):
    await client_ws.accept()
    keys = get_api_keys()
    if not keys:
        await client_ws.send_json({"error": "GEMINI_API_KEYS not configured on server."})
        await client_ws.close(code=1011)
        return

    db = SessionLocal()
    try:
        user = db.query(User).filter(User.id == user_id).first()
        user_name = user.name if user else "Friend"
        gender = user.character_gender if user else "girl"
        mem_rows = db.query(Memory).filter(Memory.user_id == user_id).order_by(Memory.importance.desc()).limit(15).all()
        memories = [m.content for m in mem_rows]
    finally:
        db.close()

    voice_name = "Puck" if gender == "boy" else "Aoede"
    system_prompt = build_system_prompt(user_name, memories, mode="voice")
    tools = get_live_tool_declarations()

    upstream_ws = None
    for key in keys:
        for model in LIVE_FALLBACK_MODELS:
            url = (
                "wss://generativelanguage.googleapis.com/ws/"
                f"google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key={key}"
            )
            try:
                upstream_ws = await websockets.connect(url, max_size=16 * 1024 * 1024)
                setup_msg = {
                    "setup": {
                        "model": f"models/{model}",
                        "generationConfig": {
                            "responseModalities": ["AUDIO"],
                            "speechConfig": {
                                "voiceConfig": {"prebuiltVoiceConfig": {"voiceName": voice_name}}
                            },
                        },
                        "systemInstruction": {"parts": [{"text": system_prompt}]},
                        "tools": tools,
                    }
                }
                await upstream_ws.send(json.dumps(setup_msg))
                break
            except Exception:
                upstream_ws = None
                continue
        if upstream_ws is not None:
            break

    if upstream_ws is None:
        await client_ws.send_json({"error": "Could not connect to live voice engine."})
        await client_ws.close(code=1011)
        return

    async def client_to_upstream():
        try:
            while True:
                data = await client_ws.receive_text()
                await upstream_ws.send(data)
        except WebSocketDisconnect:
            pass
        except Exception:
            pass

    async def upstream_to_client():
        try:
            async for msg in upstream_ws:
                if isinstance(msg, bytes):
                    msg = msg.decode("utf-8")
                await client_ws.send_text(msg)
        except Exception:
            pass

    try:
        t1 = asyncio.create_task(client_to_upstream())
        t2 = asyncio.create_task(upstream_to_client())
        done, pending = await asyncio.wait([t1, t2], return_when=asyncio.FIRST_COMPLETED)
        for p in pending:
            p.cancel()
    finally:
        try:
            await upstream_ws.close()
        except Exception:
            pass
        try:
            await client_ws.close()
        except Exception:
            pass
