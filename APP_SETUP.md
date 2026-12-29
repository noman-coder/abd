# Apps setup
## Code update (Codespaces)
unzip -o abd_complete.zip && rm abd_complete.zip && git add -A && git commit -m "Apps update" && git push

## Secrets (Settings > Secrets and variables > Actions)
SESSION_SECRET, ADMIN_USERNAME, ADMIN_PASSWORD, BREVO_API_KEY, SENDER_EMAIL, FIREBASE_SERVICE_ACCOUNT

## Ye bhi Secrets mein
API_URL = https://kwlconnect.online
APP_FIREBASE_API_KEY, APP_FIREBASE_PROJECT_ID, APP_FIREBASE_SENDER_ID, APP_FIREBASE_APP_ID_CUSTOMER, APP_FIREBASE_APP_ID_ADMIN

## Firebase
1. console.firebase.google.com par project banayen.
2. Do Android apps add karen: online.kwlconnect.khanewal_services_customer aur online.kwlconnect.khanewal_services_admin
3. google-services.json se: current_key = APP_FIREBASE_API_KEY, project_id = APP_FIREBASE_PROJECT_ID, project_number = APP_FIREBASE_SENDER_ID, mobilesdk_app_id = APP_FIREBASE_APP_ID_... (har app ka alag).
4. Project settings > Service accounts > Generate new private key. Poori JSON FIREBASE_SERVICE_ACCOUNT secret mein daalen. Ye file repo ya chat mein na daalen.

Phir server workflow aur Build APKs dobara chalayen.
