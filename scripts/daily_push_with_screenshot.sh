#!/bin/bash
# 推送异常天气截图到飞书
# Usage: bash scripts/daily_push_with_screenshot.sh

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(dirname "$SCRIPT_DIR")"
BACKEND_PORT=8898
SCREENSHOT="/tmp/weather_anomaly_$(date +%Y%m%d_%H%M%S).png"

# 加载环境变量
if [ -f "$PROJECT_DIR/.env" ]; then
    export $(grep -v '^#' "$PROJECT_DIR/.env" | xargs)
fi

echo "[$(date)] 开始天气异常推送..."

# 1. 启动后端服务（嵌入真实数据到HTML）
echo "[$(date)] 启动后端服务..."
cd "${PROJECT_DIR}" && \
    python3 -m uvicorn backend.main:app --host 127.0.0.1 --port ${BACKEND_PORT} --log-level warning &
BACKEND_PID=$!

# 等待后端启动
for i in $(seq 1 20); do
    if curl -s http://127.0.0.1:${BACKEND_PORT}/api/health > /dev/null 2>&1; then
        echo "后端服务已就绪"
        break
    fi
    sleep 1
done

# 2. 用 playwright 截取前端页面
echo "[$(date)] 截取前端页面..."
python3 -c "
from playwright.sync_api import sync_playwright
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={'width': 1920, 'height': 1080})
    page.goto('http://127.0.0.1:${BACKEND_PORT}/')
    page.wait_for_timeout(3000)
    page.screenshot(path='${SCREENSHOT}', full_page=True)
    browser.close()
print('截图完成')
" 2>&1

# 3. 停止后端服务
kill ${BACKEND_PID} 2>/dev/null || true
wait ${BACKEND_PID} 2>/dev/null || true

# 4. 推送飞书（先用卡片推送异常列表）
echo "[$(date)] 推送飞书文字报告..."
cd "${PROJECT_DIR}" && \
    python3 scripts/daily_push.py 2>&1

# 5. 推送截图
if [ -f "${SCREENSHOT}" ]; then
    echo "[$(date)] 推送截图..."
    cd "${PROJECT_DIR}" && \
    python3 -c "
import sys; sys.path.insert(0, '.')
import asyncio
from backend.feishu_pusher import get_feishu_pusher

async def push_img():
    pusher = get_feishu_pusher()
    ok = await pusher.push_screenshot('${SCREENSHOT}', '📊 今日异常天气分布图')
    print('截图推送成功' if ok else '截图推送失败')

asyncio.run(push_img())
" 2>&1
    rm -f "${SCREENSHOT}"
fi

echo "[$(date)] 天气异常推送完成"
