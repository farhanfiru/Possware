# POSWare Local Hub / Edge Server Architecture

> **Document Version:** 1.0  
> **Status:** Specification / Planned Feature  
> **Target System:** Windows PC (Local Master Hub) + Android Tablets (Local Satellites) + Supabase (Cloud Sync)

---

## 1. Executive Summary & Goal

### The Problem
In the standard cloud-first architecture, all devices (Main POS PC, Waiter Tablets, Kitchen KOT printers) communicate with **Supabase Cloud** over the internet. If the restaurant's broadband internet fiber cable drops:
* Waitstaff tablets cannot instantly broadcast occupied table updates to other tablets.
* Orders take longer or require individual device offline queues.
* Multi-device synchronization pauses until the internet is restored.

### The Solution: Local Hub / Edge Server Architecture
Turn the **Main POS PC** into a **Local Wi-Fi Server (Hub)**:
* The PC runs a lightweight, embedded HTTP and WebSocket server using Dart's official **`shelf`** library on local port `8080`.
* All waiter tablets and cashier stations on the local restaurant Wi-Fi connect **directly to the PC's local IP** (e.g. `http://192.168.1.50:8080`).
* **Zero Internet Required for Daily In-House Operations:** Waitstaff can take orders, book tables, send KOT to kitchen thermal printers, and settle bills with **< 5ms response time** over local Wi-Fi, completely immune to internet outages.
* **The PC Pushes to Cloud:** The PC maintains a local master database and asynchronously syncs all completed orders, bills, and daily sales to **Supabase Cloud** whenever internet connectivity is active.

---

## 2. Architecture Diagram

```mermaid
graph TD
    subgraph "Restaurant Local Wi-Fi Network (100% Offline-Capable)"
        T1["📱 Waiter Tablet 1 (Android)"] -->|Local Wi-Fi / REST & WebSocket| PC
        T2["📱 Waiter Tablet 2 (Android)"] -->|Local Wi-Fi / REST & WebSocket| PC
        KOT1["🖨️ KOT Printer 1 (Thejaj)"] <---|LAN / Raw ESC-POS| PC
        KOT2["🖨️ KOT Printer 2 (Fruvia)"] <---|LAN / Raw ESC-POS| PC
        KOT3["🖨️ KOT Printer 3 (Chai)"] <---|LAN / Raw ESC-POS| PC
        KOT4["🖨️ KOT Printer 4 (Smoocho)"] <---|LAN / Raw ESC-POS| PC
        BILL["🖨️ Customer Bill Printer"] <---|USB / LAN| PC

        subgraph "MAIN POS PC (WINDOWS HOST)"
            PC["💻 POSWare POS PC\n• Embedded Shelf Server (:8080)\n• Local Master DB (Hive / SQLite)\n• Realtime WebSocket Broadcaster\n• Print Dispatch Engine"]
        end
    end

    subgraph "External Cloud / Cellular Network"
        PC -->|Background Async Sync (HTTPS)| CLOUD["☁️ SUPABASE CLOUD\n• Remote Backups\n• Owner Mobile Dashboard\n• Cloud Audit Trail"]
        DELIVERY["🛵 Delivery Rider Phones\n(4G/5G Cellular Data)"] <-->|Direct Cloud Sync| CLOUD
    end
```

---

## 3. Key Components to Implement

### Component 1: Embedded `shelf` Server on Windows PC
* **File:** `lib/core/services/local_hub_server.dart`
* **Dependencies:** `shelf: ^1.4.1`, `shelf_router: ^1.1.4`, `shelf_web_socket: ^2.0.0`
* **Responsibilities:**
  - Runs inside `POSWare POS.exe` with zero external dependencies (no Apache, Nginx, or Docker).
  - Starts automatically when the app launches on the PC.
  - Serves local REST endpoints and handles a persistent WebSocket pool for instant event broadcasting.

#### Local REST Endpoints:
| Method | Endpoint | Description |
| :--- | :--- | :--- |
| `GET` | `/api/status` | Heartbeat & server metadata (server name, time, version). |
| `GET` | `/api/tables` | Live list of dining tables and occupancy status. |
| `POST` | `/api/tables/lock` | Concurrency lock for occupying/releasing a table. |
| `GET` | `/api/orders` | Active orders list for all staff / counters. |
| `POST` | `/api/orders` | Create or update an order (triggers KOT print instantly on PC). |
| `POST` | `/api/orders/cancel` | Cancel an order and notify kitchen printers. |
| `GET` | `/api/bills` | Unpaid and recent bills. |
| `POST` | `/api/bills/settle` | Settle payment (Cash, GPay, Split). |
| `GET` | `/api/products` | Menu products catalog and availability. |
| `GET` | `/api/shops` | Active shops list. |
| `WS` | `/ws/live` | WebSocket stream broadcasting table, order, and bill state changes to all connected tablets. |

---

### Component 2: Tablet Satellite Client Mode
* **File:** `lib/core/services/local_satellite_client.dart`
* **Responsibilities:**
  - Used when the app runs in **Satellite Mode** on Android tablets.
  - Connects to `http://<PC_LOCAL_IP>:8080/api/...`.
  - Connects to `ws://<PC_LOCAL_IP>:8080/ws/live` for instant UI updates.
  - Auto-discovers the PC server IP on the Wi-Fi network using mDNS (`posware-server.local`) or allows manual IP configuration in Settings.

---

### Component 3: Data Repository Routing Layer
* **File:** `lib/data/repositories/pos_data_repository.dart`
* **Behavior:**
  - Abstracts data calls so UI screens remain **100% identical**:
    ```dart
    abstract class PosDataRepository {
      Future<List<DiningTable>> getTables();
      Future<SaveOrderResult> saveOrder(OrderModel order, List<OrderItem> items);
      Future<bool> recordPayment(String billId, Map<String, dynamic> paymentData);
      Stream<PosRealtimeEvent> get liveEvents;
    }
    ```
  - **Host Mode Implementation:** Reads/writes to local storage, triggers local KOT prints, notifies WebSockets, and enqueues cloud sync.
  - **Satellite Mode Implementation:** Dispatches HTTP requests to the PC Hub Server.
  - **Cloud Direct Mode Implementation:** Fallback for standalone single-tablet use without a PC.

---

### Component 4: Background Cloud Sync Engine
* **File:** `lib/core/services/cloud_sync_engine.dart`
* **Behavior:**
  - Runs strictly on the Main POS PC.
  - Maintains a local transactional queue of finalized orders, settled bills, and customer entries.
  - When the internet is connected, it flushes the queue to Supabase in batches.
  - Pulls any menu changes or price updates made by the Admin from Supabase to the local PC.

---

## 4. Delivery App Handling (Special Hybrid Flow)

> [!IMPORTANT]
> **Delivery Riders use 4G/5G Cellular Data outside the restaurant!**  
> Delivery phones cannot connect to `192.168.1.50` (local Wi-Fi) once they leave the shop.

**How Delivery is handled smoothly:**
1. Waitstaff takes a Delivery order on tablet $\rightarrow$ sent to PC over local Wi-Fi.
2. PC marks the order as `DELIVERY` and saves it locally.
3. PC immediately pushes the order to **Supabase Cloud**.
4. The **POSWare Delivery App** on the rider's phone listens to **Supabase Realtime** and receives the order popup instantly on their mobile data.
5. When the rider collects cash at the customer's door, the rider app marks payment in **Supabase**.
6. The PC pulls the completed delivery status from Supabase and marks the bill paid.

---

## 5. Network & Hardware Configuration Checklist

When setting up the local PC as the server:

1. **Static IP / DHCP Reservation:**
   - On the Wi-Fi router, reserve a fixed local IP for the PC (e.g. `192.168.1.50`).
2. **Windows Defender Firewall Rule:**
   - In Windows Firewall, create an Inbound Rule allowing TCP port `8080` for Private Networks.
3. **Power & Sleep Settings:**
   - In Windows Power Options, set **"Put the computer to sleep"** to **Never** when plugged in.
4. **Reliable Wi-Fi Router:**
   - A dual-band Gigabit Wi-Fi router (Wi-Fi 6 recommended) dedicated to POS devices and KOT printers ensures sub-5ms internal packet delivery.

---

## 6. What Stays 100% Unchanged

The following components require **zero alterations**:
* **All UI Screens & Dialogs:** POS Terminal, Tables Grid, Active Orders, Payments, Daily Sales, Menu Management, Printer Settings.
* **All Domain Models:** `OrderModel`, `Bill`, `OrderItem`, `BillItem`, `PosPrinter`, `Shop`.
* **Thermal Printing:** The ESC/POS binary ticket builder (`EscPosBuilder`) and printer drivers remain identical.
* **Supabase SQL Schema:** Table schemas, foreign keys, and RLS policies remain identical.

---

## 7. Implementation Roadmap (When Ready to Build)

| Phase | Milestone | Effort |
| :---: | :--- | :---: |
| **Phase 1** | Implement `lib/core/services/local_hub_server.dart` with `shelf` REST routes & WebSocket. | ~4–5 hours |
| **Phase 2** | Implement `lib/core/services/local_satellite_client.dart` with HTTP client & local WS listener. | ~3 hours |
| **Phase 3** | Add "System Role: Master Hub / Satellite / Cloud" toggle in Settings with IP input & auto-discovery. | ~2 hours |
| **Phase 4** | Route `PosProvider` billing and table mutations through the active repository mode. | ~3 hours |
| **Phase 5** | Test full offline scenario: Unplug WAN fiber cable and verify multi-tablet orders, live table booking, and KOT prints. | ~2 hours |
