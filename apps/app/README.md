# Flutter App

Flutter client scaffold for Windows, macOS, Linux, Android, and iOS. The
application uses Riverpod, go_router, Dio, and flutter_secure_storage.

## Requirements

- Flutter stable SDK (3.50.1 or later)
- Platform-specific build tools:
  - Android: Android Studio/SDK command-line tools and accepted Android SDK
    licenses
  - Windows: Visual Studio with the Desktop development with C++ workload
  - macOS/iOS: macOS with Xcode
  - Linux: Linux desktop build dependencies

## Run

From `apps/app`, fetch packages and launch on a configured device:

```sh
flutter pub get
flutter run --dart-define=API_BASE_URL=http://localhost:3000/api/v1
```

Set `API_BASE_URL` at build/run time. For an Android emulator connecting to an
API on the host machine, use
`http://10.0.2.2:3000/api/v1`; desktop builds can use
`http://localhost:3000/api/v1`.

The source is organized under `lib/core`, `lib/features`, and
`lib/shared/widgets`. Feature folders use `data`, `models`, and `screens`
subdirectories.
