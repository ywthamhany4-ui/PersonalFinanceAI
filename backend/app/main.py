from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from app.core.config import settings
from app.core.sync_diagnostics import SyncDiagnosticsMiddleware
from app.api.routes import health, transactions, budgets, categories, dashboard, notifications

app = FastAPI(title=settings.app_name, version="0.1.0", description="Personal finance API protected by Firebase Authentication.")
app.add_middleware(CORSMiddleware, allow_origins=settings.cors_origin_list, allow_credentials=True, allow_methods=["*"], allow_headers=["*"])
app.add_middleware(SyncDiagnosticsMiddleware, prefix=settings.api_v1_prefix)
app.include_router(health.router)
for router in (transactions.router, budgets.router, categories.router, dashboard.router, notifications.router):
    app.include_router(router, prefix=settings.api_v1_prefix)


@app.get("/")
def root():
    return {"name": settings.app_name, "status": "running", "docs": "/docs"}
