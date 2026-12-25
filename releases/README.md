# Releases

This folder is tracked in Git and automatically populated whenever you run a Flutter **release** build on any cloned machine:

| Platform | Command | Output File |
| --- | --- | --- |
| **Android APK** | `flutter build apk --release` | `releases/jetlag-app-release.apk` |
| **Android Split APKs** | `flutter build apk --release --split-per-abi` | `releases/jetlag-app-<abi>-release.apk` |
| **Android App Bundle** | `flutter build appbundle --release` | `releases/jetlag-app-release.aab` |
| **Linux** | `flutter build linux --release` | `releases/jetlag-app-linux-release.tar.gz` |
| **Windows** | `flutter build windows --release` | `releases/jetlag-app-windows-release.zip` |

Debug builds (`flutter run`) do not modify this folder.
