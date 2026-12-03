# iOS Shortcut & Background Push Guide

Send photos, 4K videos, PDFs, links, and text directly from the iOS Share Sheet to any registered device — with dynamic device selection and full Hebrew/Unicode filename support.

---

## Part 1: Build the "Send via AeroDrop" iOS Shortcut

### Prerequisites
- Your Oracle server HTTPS URL (e.g., `https://drop.example.com`)
- Your persistent `API_KEY` from `server/.env`
- At least one non-iPhone target device registered via the AeroDrop Web App

---

### Shortcut Step-by-Step Actions

Open the **Shortcuts** app on iPhone, tap **+** to create a new Shortcut, enable **Show in Share Sheet** (accepting Images, Media, Files, URLs, Text, PDFs), and add these actions in order:

#### 1. Fetch Registered Target Devices
1. Add **URL**:
   ```text
   https://YOUR_SERVER_DOMAIN/api/devices?format=shortcuts&exclude_type=iphone
   ```
2. Add **Get Contents of URL**:
   - **Method**: `GET`
   - **Headers**:
     - Key: `X-API-Key` -> Value: `YOUR_API_KEY`
3. Add **Get Dictionary from Input** (using `Contents of URL`).
4. Add **Get Dictionary Value**:
   - **Get**: `All Keys`
   - **from**: `Dictionary`
   - Set variable `DeviceKeys` (for clarity).

#### 2. Smart Target Selection (`Count` + `Choose from List`)
5. Add **Count** (`Items` in `DeviceKeys`).
6. Add **If** `Count` **is** `0`:
   - Add **Show Alert**: `"No target devices registered. Add a PC or Mac in AeroDrop Web first."`
   - Add **Stop This Shortcut**.
7. **Otherwise**, add nested **If** `Count` **is** `1`:
   - Add **Get Item from List**: `First Item` from `DeviceKeys` -> assign to variable `SelectedName`.
8. **Otherwise** (multiple devices):
   - Add **Choose from List** over `DeviceKeys` (Prompt: `"Send via AeroDrop to:"`) -> assign to variable `SelectedName`.
9. After the If block, add **Get Dictionary Value**:
   - **Get**: `Value` for **Key**: `SelectedName` in `Dictionary` -> assign to variable `TargetTopic`.

#### 3. Upload Each Shared Item (`Repeat with Each`)
10. Add **Repeat with Each** over `Shortcut Input`:
    - Add **Get Details of Files** / **Get Type** on `Repeat Item` (or check **If** `Repeat Item` **is** `URL` / `Text` vs file):

    **Branch A — Text or URL (`POST`)**
    - Use when `Repeat Item` is a `URL`, `Text`, or `Rich Text` (without file extension):
    - Add **Get Contents of URL**:
      - **URL**: `https://YOUR_SERVER_DOMAIN/` + `TargetTopic`
      - **Method**: `POST`
      - **Headers**:
        - `X-API-Key`: `YOUR_API_KEY`
        - `Content-Type`: `text/plain; charset=utf-8`
        - `Title`: `iPhone` *(keep header values ASCII-only)*
      - **Request Body**: `File` (or `Text`) -> `Repeat Item`

    **Branch B — Photo, Video, PDF, or File (`PUT` with UTF-8 Query Filename)**
    > **Critical UTF-8 / Hebrew Rule:** Never pass filenames inside the `Filename` HTTP header. iOS/browsers reject or mangle non-ASCII headers. Always pass the URL-encoded filename via `?filename=`.
    - Add **Get Name** of `Repeat Item` -> `RawName`
    - Add **Get Details of Files** -> `File Extension` of `Repeat Item` -> `RawExt` (or use `RawName` if it already includes the extension; verify in Quick Look or build `RawName.RawExt` when needed).
    - Add **URL Encode** (`Encode` -> `RawName` + `.` + `RawExt` or `Name with Extension`) -> `EncodedFilename`.
    - Add **Get Contents of URL**:
      - **URL**: `https://YOUR_SERVER_DOMAIN/` + `TargetTopic` + `?filename=` + `EncodedFilename`
      - **Method**: `PUT`
      - **Headers**:
        - `X-API-Key`: `YOUR_API_KEY`
        - `Title`: `iPhone`
        - `Tags`: `iphone,aerodrop`
      - **Request Body**: `File` -> `Repeat Item`

11. End **Repeat**.
12. *(Optional)* Add **Show Notification**: `"Sent to SelectedName"`.

---

## Part 2: Receive Files on iPhone via Official `ntfy` App

Because your Oracle `ntfy` instance sets `upstream-base-url: "https://ntfy.sh"` and `auth-default-access: "deny-all"`, background push notifications work natively via Apple APNs while keeping file bytes private on your Oracle server.

1. Install **ntfy** from the iOS App Store.
2. Open **Settings -> Default server** and enter your Oracle HTTPS URL (`https://YOUR_SERVER_DOMAIN`).
3. Create or retrieve an authenticated user token on Oracle:
   ```bash
   docker exec aerodrop-ntfy ntfy token add --label="iphone" aerodrop
   ```
   Or sign in using the `aerodrop` account configured in `server/.env` under **Settings -> Users -> Add new user**.
4. Tap **+** to subscribe to your iPhone's `drop-...` topic from the AeroDrop Web App.
5. Files, images, and links sent to your iPhone from the Web App or Windows Quick Picker will now wake the iPhone and arrive immediately.
