name: Build Android APK

on:
  push:
    branches: [ main ]
  pull_request:
    branches: [ main ]
  workflow_dispatch:

jobs:
  build:
    runs-on: ubuntu-latest

    steps:
      - name: Checkout code
        uses: actions/checkout@v4

      - name: Set up Java
        uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'

      - name: Set up Flutter
        uses: subosito/flutter-action@v2
        with:
          flutter-version: '3.50.2'
          channel: 'stable'
          cache: true

      - name: Ensure Android project files exist
        run: |
          if [ ! -f "android/app/build.gradle" ] && [ ! -f "android/app/build.gradle.kts" ]; then
            cp pubspec.yaml /tmp/pubspec.yaml.bak
            cp lib/main.dart /tmp/main.dart.bak || true
            flutter create --platforms=android --project-name attendance_app .
            cp /tmp/pubspec.yaml.bak pubspec.yaml
            if [ -f /tmp/main.dart.bak ]; then
              cp /tmp/main.dart.bak lib/main.dart
            fi
          fi

      - name: Configure Android permissions & MainActivity
        run: |
          MAIN_KT=$(find android/app/src/main -name "MainActivity.kt" | head -n 1)
          if [ -n "$MAIN_KT" ]; then
            cat <<'EOF' > "$MAIN_KT"
          package com.example.attendance_app

          import io.flutter.embedding.android.FlutterFragmentActivity

          class MainActivity: FlutterFragmentActivity()
          EOF
          fi

          MANIFEST=$(find android/app/src/main -name "AndroidManifest.xml" | head -n 1)
          if [ -n "$MANIFEST" ]; then
            python3 - <<'PYEOF'
          from pathlib import Path
          p = Path("${MANIFEST}")
          if not p.exists():
              p = Path("android/app/src/main/AndroidManifest.xml")
          if p.exists():
              txt = p.read_text(encoding="utf-8")
              perms = [
                  '<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>',
                  '<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>',
                  '<uses-permission android:name="android.permission.CAMERA"/>',
                  '<uses-permission android:name="android.permission.USE_BIOMETRIC"/>',
                  '<uses-permission android:name="android.permission.USE_FINGERPRINT"/>',
              ]
              for perm in perms:
                  if perm not in txt:
                      txt = txt.replace("<application", perm + "\n    <application", 1)
              p.write_text(txt, encoding="utf-8")
          PYEOF
          fi

          python3 - <<'PYEOF'
          import re
          from pathlib import Path

          for name in ["android/app/build.gradle", "android/app/build.gradle.kts"]:
              p = Path(name)
              if p.exists():
                  txt = p.read_text(encoding="utf-8")
                  txt = re.sub(r"minSdk\s*=?\s*\d+", "minSdk = 21", txt)
                  txt = re.sub(r"minSdkVersion\s+\d+", "minSdkVersion 21", txt)
                  p.write_text(txt, encoding="utf-8")
          PYEOF

      - name: Install dependencies
        run: flutter pub get

      - name: Build release APK
        run: flutter build apk --release

      - name: Upload APK artifact
        if: success()
        uses: actions/upload-artifact@v4
        with:
          name: app-release-apk
          path: build/app/outputs/flutter-apk/app-release.apk
