# Build VTeen.ipa on a Mac (unsigned, ready for Sideloadly / AltStore / ESign)
#
#   ./ios/build-ipa.sh
#
# Output: ios/build/VTeen-unsigned.ipa

set -euo pipefail

cd "$(dirname "$0")"

SCHEME="VTeen"
PROJECT="VTeen.xcodeproj"
CONFIGURATION="Release"
APP_NAME="VTeen"
BUILD_DIR="build"
VERSION="${1:-1.0.0}"

if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "xcodebuild not found — this script must run on macOS with Xcode installed." >&2
    exit 1
fi

echo "==> Building $APP_NAME $VERSION"

xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -sdk iphoneos \
    -derivedDataPath "$BUILD_DIR" \
    -allowProvisioningUpdates \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGN_ENTITLEMENTS="" \
    ENABLE_BITCODE=NO \
    ARCHS="arm64" \
    ONLY_ACTIVE_ARCH=NO \
    MARKETING_VERSION="$VERSION" \
    build

APP_PATH="$BUILD_DIR/Build/Products/$CONFIGURATION-iphoneos/$APP_NAME.app"

if [ ! -d "$APP_PATH" ]; then
    echo "Build output missing: $APP_PATH" >&2
    exit 1
fi

echo "==> Packaging IPA"

rm -rf Payload "$BUILD_DIR/$APP_NAME-unsigned.ipa"
mkdir -p Payload
cp -R "$APP_PATH" Payload/
rm -rf "Payload/$APP_NAME.app/_CodeSignature"
rm -f "Payload/$APP_NAME.app/embedded.mobileprovision"

zip -qry "$BUILD_DIR/$APP_NAME-unsigned.ipa" Payload
rm -rf Payload

echo "==> Done: $BUILD_DIR/$APP_NAME-unsigned.ipa"
ls -lh "$BUILD_DIR/$APP_NAME-unsigned.ipa"
