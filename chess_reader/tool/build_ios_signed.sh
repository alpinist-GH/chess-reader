#!/usr/bin/env bash
# Builds a signed, App Store-ready .ipa for TestFlight — the local equivalent
# of the `ios-testflight` Codemagic workflow (minus the upload, which needs a
# GUI login and isn't scriptable).
#
# One-time setup before the first run:
#   1. Sign into your Apple ID in Xcode (Xcode -> Settings -> Accounts).
#   2. ios/Runner.xcodeproj must have CODE_SIGN_STYLE = Automatic and
#      DEVELOPMENT_TEAM = 8CZSU66MX5 (already committed in the project).
#      Xcode creates/reuses the Apple Distribution cert + App Store
#      provisioning profile automatically on first archive.
#
# Run on macOS (Flutter + Xcode required):
#   tool/build_ios_signed.sh
#
# Output: build/ios/ipa/ChessBook Reader.ipa (signed, ready to upload)
#
# To upload to TestFlight: open the free "Transporter" app from the Mac App
# Store, sign in with the same Apple ID, drag the .ipa in, and click Deliver.
set -euo pipefail

cd "$(dirname "$0")/.."

# Swift Package Manager is enabled in pubspec.yaml: ONNX Runtime's CocoaPods
# archives are no longer downloadable. Plugins without SPM support (such as
# multistockfish) are still built through CocoaPods.
flutter build ipa --release

echo
echo "Signed IPA: build/ios/ipa/"
ls -la build/ios/ipa/*.ipa
echo
echo "To upload to TestFlight: open Transporter, sign in, drag the .ipa in, click Deliver."
