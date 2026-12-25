# Firebase Realtime Database Setup

Jet Lag: Hide & Seek uses **Firebase Realtime Database** to sync lobbies, live GPS, questions, cards, and round events between players. Firebase's free **Spark** plan is enough for regular play.

## 1. Create a Realtime Database

1. Open the [Firebase Console](https://console.firebase.google.com/) and click **Create a project** (Google Analytics is optional and can be turned off).
2. In the left sidebar, go to **Build → Realtime Database** and click **Create Database**.
3. Pick the region closest to your players (e.g., `europe-west1` or `us-central1`).
4. Choose **Start in locked mode** and click **Enable**.
5. On the **Data** tab, copy your database URL from the top bar. It looks like:
   - `https://<your-project-id>-default-rtdb.<region>.firebasedatabase.app` (or `*.firebaseio.com`)

## 2. Set the Database Rules

1. Open the **Rules** tab inside **Realtime Database**.
2. Replace the rules with the following and click **Publish**:

```json
{
  "rules": {
    ".read": false,
    ".write": false,
    "room-metadata": {
      ".read": true,
      ".write": true
    },
    "rooms": {
      "$room": {
        ".read": "$room.matches(/^jetlag-hs-[a-z0-9]{10,}$/)",
        ".write": "$room.matches(/^jetlag-hs-[a-z0-9]{10,}$/)"
      }
    }
  }
}
```

This blocks reading or listing `/` and `/rooms`, lets players with a generated 10-character room code sync their lobby, and allows `room-metadata` to track active rooms so old rooms are automatically cleaned up past the 5-room limit.

## 3. Add the URL in the App

1. Open the app and go to **Settings → Sync Server**.
2. Paste your Realtime Database URL into **Firebase Realtime Database URL**.
3. Tap **Save URL**.

Other players can either enter the same URL in **Settings → Sync Server**, or simply scan your **Invite QR code** / open your **Invite Link** to connect and save it automatically.
