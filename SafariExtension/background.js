// AudioRouter Safari Companion - Background Service Worker
// Discovers active audible tabs and reports identity to AudioRouter via local IPC.
// Zero DOM inspection, zero page text reading, zero external network access.

const HOST_PORT = 49200;
const HOST_URL = `ws://127.0.0.1:${HOST_PORT}`;
let socket = null;
let reconnectTimer = null;

function connectLocalHost() {
    if (socket && (socket.readyState === WebSocket.OPEN || socket.readyState === WebSocket.CONNECTING)) {
        return;
    }

    try {
        socket = new WebSocket(HOST_URL);

        socket.onopen = () => {
            console.log("[AudioRouter] Connected to local engine host.");
            sendIPCMessage("session_handshake", null);
            syncAllTabs();
        };

        socket.onclose = () => {
            console.log("[AudioRouter] Disconnected from engine host. Retrying...");
            scheduleReconnect();
        };

        socket.onerror = (err) => {
            console.warn("[AudioRouter] Host socket error:", err);
            socket.close();
        };
    } catch (e) {
        scheduleReconnect();
    }
}

function scheduleReconnect() {
    if (reconnectTimer) clearTimeout(reconnectTimer);
    reconnectTimer = setTimeout(connectLocalHost, 3000);
}

function sendIPCMessage(method, tabPayload) {
    if (!socket || socket.readyState !== WebSocket.OPEN) return;

    const msg = {
        jsonrpc: "2.0",
        method: method,
        tab: tabPayload,
        timestamp: Date.now() / 1000.0
    };

    socket.send(JSON.stringify(msg));
}

function extractOrigin(url) {
    try {
        const u = new URL(url);
        return u.hostname.replace(/^www\./, "");
    } catch {
        return null;
    }
}

function buildTabPayload(tab) {
    return {
        tabID: String(tab.id),
        windowID: tab.windowId !== undefined ? String(tab.windowId) : null,
        url: tab.url || null,
        origin: tab.url ? extractOrigin(tab.url) : null,
        title: tab.title || null,
        isAudible: tab.audible || false
    };
}

function syncAllTabs() {
    chrome.tabs.query({}, (tabs) => {
        if (!tabs) return;
        for (const tab of tabs) {
            sendIPCMessage("tab_opened", buildTabPayload(tab));
        }
    });
}

// ── Tab Event Listeners ──

chrome.tabs.onCreated.addListener((tab) => {
    sendIPCMessage("tab_opened", buildTabPayload(tab));
});

chrome.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
    const isAudibleChange = changeInfo.audible !== undefined;
    const isMetadataChange = changeInfo.title !== undefined || changeInfo.url !== undefined;

    if (isAudibleChange) {
        sendIPCMessage("tab_audible_changed", buildTabPayload(tab));
    } else if (isMetadataChange) {
        sendIPCMessage("tab_updated", buildTabPayload(tab));
    }
});

chrome.tabs.onRemoved.addListener((tabId, removeInfo) => {
    sendIPCMessage("tab_closed", {
        tabID: String(tabId),
        windowID: removeInfo.windowId !== undefined ? String(removeInfo.windowId) : null,
        url: null,
        origin: null,
        title: null,
        isAudible: false
    });
});

// Periodic heartbeat
setInterval(() => {
    sendIPCMessage("heartbeat", null);
}, 10000);

connectLocalHost();
