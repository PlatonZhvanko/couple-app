"""Диагностика (только чтение): что лежит в Supabase для турнира 6 декабря. Без имён клиентов."""
import os, requests
U = os.environ["SUPABASE_URL"].rstrip("/"); K = os.environ["SUPABASE_SERVICE_KEY"].strip()
H = {"apikey": K, "Authorization": f"Bearer {K}"}
r = requests.get(f"{U}/rest/v1/records", headers=H, params={"select": "id,payload,updated_at,deleted_at", "kind": "eq.planner.event", "limit": "5000"}, timeout=60)
print("статус", r.status_code)
rows = r.json()
n = 0
for x in rows:
    p = x.get("payload") or {}
    if p.get("source") != "yclients" or not str(p.get("start", "")).startswith("2026-12-06"): continue
    n += 1
    print("запись:", p.get("start"), "scope:", p.get("scope"), "название:", str(p.get("title"))[:60], "ycGroup:", p.get("ycGroup"),
          "ycJoint:", p.get("ycJoint"), "ycClients:", len(p.get("ycClients") or []), "updated:", x.get("updated_at"), "deleted:", x.get("deleted_at"), "ключи:", sorted(k for k in p if k.startswith("yc")))
print("всего yclients-записей на 6 декабря:", n)
hb = requests.get(f"{U}/rest/v1/records", headers=H, params={"select": "payload", "kind": "eq.sys.heartbeat"}, timeout=30).json()
for h in hb: print("heartbeat:", str((h.get("payload") or {}).get("lastRun")), str((h.get("payload") or {}).get("summary"))[:300])
