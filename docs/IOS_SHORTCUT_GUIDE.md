# iOS Shortcut & Background Push Guide

Send photos, 4K videos, PDFs, links, and text directly from the iOS Share Sheet to any registered device — with live device selection and full UTF-8/Hebrew filename support.

---

## Part 1: Build the "Send via AeroDrop" iOS Shortcut

### Prerequisites
- Your AeroDrop server HTTPS URL (e.g., `https://drop.example.com`)
- Your persistent `API_KEY` from `server/.env` (also shown in Web App -> `+ Add Device -> iPhone`)
- At least one non-iPhone target device registered via the AeroDrop Web App

---

### Shortcut Step-by-Step Actions

Open the **Shortcuts** app on iPhone, tap **+** to create a new Shortcut, enable **Show in Share Sheet** (accepting Apps, Images, Media, Files, URLs, Text, PDFs), and add these actions in order:

#### 1. Fetch Registered Target Devices (`format=targets`)
1. Add **Get Contents of URL**:
   - **URL**: `https://YOUR_SERVER_DOMAIN/api/devices?format=targets&exclude_type=iphone`
   - **Method**: `GET`
   - **Headers**:
     - Key: `X-API-Key` -> Text: `YOUR_API_KEY`
2. Add **Get Dictionary from Input** (using `Contents of URL`) -> save output as `devices_dict` (or use magic variable `Dictionary`).
3. Add **Get Dictionary Value**:
   - **Get**: `Value` for **Key**: `targets` in `devices_dict`
   - Save output into variable `target_list`.
   *(Why `format=targets`? Reading the key `targets` uses Shortcuts' default `Value` mode cleanly without needing `All Keys`.)*

#### 2. Device Picker Menu (`Count` + `Choose from List`)
4. Add **Count** (`Items` in `target_list`).
5. Add **If** `Count` **is** `0`:
   - Add **Show Alert**: `"No target devices found. Add a PC/Mac in AeroDrop Web first."`
   - Add **Stop This Shortcut**.
6. **Otherwise**:
   - Add **Choose from List** over `target_list` (Prompt: `"Send via AeroDrop to:"`) -> save output into variable `selected_name`.
   *(Tip: Keeping no `Count is 1` skip ensures the AirDrop-style picker menu pops up even with one target device; add an `If Count is 1 -> Get First Item` branch only if you want silent auto-send.)*
7. After **End If**, add **Get Dictionary Value**:
   - **Get**: `Value` for **Key**: `selected_name` in `devices_dict` -> save output into variable `target_topic`.

#### 3. Upload Each Shared Item (`Repeat with Each`)
8. Add **Repeat with Each** over `Shortcut Input`:
   - Add **Get Details of Files** -> `File Extension` of `Repeat Item`

   **Branch A — `If File Extension does not have any value` (Text or URL -> `POST`)**
   - Add **Get Contents of URL**:
     - **URL**: `https://YOUR_SERVER_DOMAIN/[target_topic]`
     - **Method**: `POST`
     - **Headers**:
       - `X-API-Key`: `YOUR_API_KEY`
       - `Content-Type`: `text/plain; charset=utf-8`
     - **Request Body**: `File` -> `Repeat Item`

   **Branch B — `Otherwise` (Photo, Video, PDF, or File -> `PUT` with UTF-8 Query Filename)**
   > **Critical UTF-8 / Unicode Rule:** Never pass filenames inside the `Filename` HTTP header. Always pass the URL-encoded filename via `?filename=`.
   - Add **Get Details of Files** -> `Name` of `Repeat Item`
   - Add **URL Encode** (`Encode` -> `[Name].[File Extension]`) -> `URL Encoded Text`
   - Add **Get Contents of URL**:
     - **URL**: `https://YOUR_SERVER_DOMAIN/[target_topic]?filename=[URL Encoded Text]`
     - **Method**: `PUT`
     - **Headers**:
       - `X-API-Key`: `YOUR_API_KEY`
     - **Request Body**: `File` -> `Repeat Item`

9. End **If**, End **Repeat**.
10. *(Optional)* Add **Show Notification**: `"Sent to [selected_name]"`.

---

## Part 2: Receive Files on iPhone via Official `ntfy` App

Because your AeroDrop `ntfy` instance sets `upstream-base-url: "https://ntfy.sh"` and `auth-default-access: "deny-all"`, background push notifications wake the iPhone natively via Apple APNs while keeping file bytes private on your own server.

1. Install **ntfy** from the iOS App Store.
2. Open **Settings -> Default server** and enter your server HTTPS URL (`https://YOUR_SERVER_DOMAIN`).
3. Retrieve or create a user token on your server:
   ```bash
   docker exec aerodrop-ntfy ntfy token add --label="iphone" aerodrop
   ```
   Or sign in using the `aerodrop` account (`NTFY_INTERNAL_PASSWORD` in `server/.env`) under **Settings -> Users -> Add new user**.
4. Tap **+** to subscribe to your iPhone's `drop-...` topic from the AeroDrop Web App (`Manage Devices -> iPhone`).
5. Files, photos, and links sent from the Web App or Windows/Mac clients will wake the iPhone and deliver immediately.
