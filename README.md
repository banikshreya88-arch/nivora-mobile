# NIVORA — Personal Mobile AI Assistant

**Tagline:** *Your AI Companion. Always with you.*

## Folder Structure
- `backend/` — Python FastAPI + PostgreSQL + WebSocket Real-Time Voice + NIVORA AI Brain
- `android_app/` — Flutter UI + Kotlin Native Android Assistant Layer
- `.github/workflows/build_apk.yml` — Automatic Cloud APK Builder

## Step 1: Deploy Backend (`backend/`)
1. Create a free PostgreSQL database on Render / Neon / Supabase and copy `DATABASE_URL`.
2. Deploy `backend/` on Render / Railway (`uvicorn app.main:app --host 0.0.0.0 --port $PORT`).
3. Set Environment Variables:
   - `GEMINI_API_KEYS`: your comma-separated API keys
   - `DATABASE_URL`: your PostgreSQL connection string

## Step 2: Build Android APK (`android_app/`)
1. Upload the contents of `nivora_mobile/` to a new GitHub repository.
2. Open the **Actions** tab on GitHub and run **Build NIVORA Android APK** (or push to `main`).
3. Download **NIVORA-Android-APK** (`app-release.apk`) and install it on your Android phone.
4. On the Welcome screen, enter your name, choose Boy/Girl, and paste your deployed Backend URL!
