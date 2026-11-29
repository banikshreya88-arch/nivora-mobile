import base64
import json
from typing import Optional
from fastapi import Depends, FastAPI, File, Form, HTTPException, UploadFile, WebSocket
from fastapi.middleware.cors import CORSMiddleware
from google.genai import types
from pydantic import BaseModel
from sqlalchemy.orm import Session

from .ai_brain import build_system_prompt, call_ai_auto, parse_structured_reply, synthesize_tts_bytes
from .db import ChatMessage, Memory, User, get_db, init_db
from .ws_live import handle_live_websocket

app = FastAPI(title="NIVORA Mobile AI Backend", version="1.0.0")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)


@app.on_event("startup")
def on_startup():
    init_db()


class UserSetupRequest(BaseModel):
    name: str
    character_gender: str = "girl"


@app.get("/health")
def health():
    return {"status": "ok", "service": "NIVORA Mobile AI Backend"}


@app.post("/api/user/setup")
def setup_user(payload: UserSetupRequest, db: Session = Depends(get_db)):
    user = User(name=payload.name.strip(), character_gender=payload.character_gender)
    db.add(user)
    db.commit()
    db.refresh(user)

    mem = Memory(user_id=user.id, category="fact", content=f"The user's name is {user.name}.", importance=5)
    db.add(mem)
    db.commit()
    return {"id": user.id, "name": user.name, "character_gender": user.character_gender}


@app.get("/api/user/{user_id}")
def get_user(user_id: str, db: Session = Depends(get_db)):
    user = db.query(User).filter(User.id == user_id).first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")
    return {"id": user.id, "name": user.name, "character_gender": user.character_gender}


@app.post("/api/chat")
async def text_and_vision_chat(
    user_id: str = Form(...),
    message: str = Form(""),
    include_tts: bool = Form(True),
    image: Optional[UploadFile] = File(None),
    db: Session = Depends(get_db),
):
    user = db.query(User).filter(User.id == user_id).first()
    if not user:
        raise HTTPException(status_code=404, detail="User not found")

    mem_rows = db.query(Memory).filter(Memory.user_id == user_id).order_by(Memory.importance.desc()).limit(15).all()
    memories = [m.content for m in mem_rows]
    sys_prompt = build_system_prompt(user.name, memories, mode="text") + "\nAlways prefix reply with <LANG>xx</LANG> (bn, hi, en, ta, te, mr, gu, kn, ml)."

    parts = []
    if message.strip():
        parts.append(types.Part.from_text(text=message.strip()))
    if image is not None:
        img_bytes = await image.read()
        parts.append(types.Part.from_bytes(data=img_bytes, mime_type=image.content_type or "image/jpeg"))
        if not message.strip():
            parts.append(types.Part.from_text(text="Describe this photo in detail in my language."))

    if not parts:
        raise HTTPException(status_code=400, detail="Provide a message or an image.")

    resp = call_ai_auto([types.Content(role="user", parts=parts)], sys_prompt)
    parsed = parse_structured_reply(resp.text or "")

    for m_text in parsed["memories"]:
        exists = db.query(Memory).filter(Memory.user_id == user_id, Memory.content == m_text).first()
        if not exists:
            db.add(Memory(user_id=user_id, category="fact", content=m_text, importance=4))

    db.add(ChatMessage(user_id=user_id, role="user", text=message.strip() or "[Photo]"))
    db.add(
        ChatMessage(
            user_id=user_id,
            role="assistant",
            text=parsed["reply"],
            blackboard_json=json.dumps(parsed["blackboard"]) if parsed["blackboard"] else None,
        )
    )
    db.commit()

    audio_b64 = None
    if include_tts and parsed["reply"]:
        tts_bytes = await synthesize_tts_bytes(parsed["reply"], user.character_gender, parsed["language"])
        if tts_bytes:
            audio_b64 = base64.b64encode(tts_bytes).decode("utf-8")

    return {
        "reply": parsed["reply"],
        "language": parsed["language"],
        "blackboard": parsed["blackboard"],
        "audio_base64": audio_b64,
    }


@app.get("/api/memories/{user_id}")
def list_memories(user_id: str, db: Session = Depends(get_db)):
    rows = db.query(Memory).filter(Memory.user_id == user_id).order_by(Memory.importance.desc()).all()
    return [{"id": r.id, "category": r.category, "content": r.content} for r in rows]


@app.delete("/api/memories/{memory_id}")
def delete_memory(memory_id: str, db: Session = Depends(get_db)):
    db.query(Memory).filter(Memory.id == memory_id).delete()
    db.commit()
    return {"deleted": True}


@app.get("/api/chat/history/{user_id}")
def chat_history(user_id: str, db: Session = Depends(get_db)):
    rows = db.query(ChatMessage).filter(ChatMessage.user_id == user_id).order_by(ChatMessage.created_at.asc()).limit(100).all()
    return [
        {
            "id": r.id,
            "role": r.role,
            "text": r.text,
            "blackboard": json.loads(r.blackboard_json) if r.blackboard_json else None,
        }
        for r in rows
    ]


@app.websocket("/ws/live")
async def live_voice_endpoint(websocket: WebSocket, user_id: str = ""):
    await handle_live_websocket(websocket, user_id)
