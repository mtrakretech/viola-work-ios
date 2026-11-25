#!/bin/bash
# Installs the centred launch screen + logo image into the generated iOS project.
set -e
for f in ios/App/App/Assets.xcassets/Splash.imageset/*.png; do cp assets/splash.png "$f"; done
cp native/LaunchScreen.storyboard ios/App/App/Base.lproj/LaunchScreen.storyboard
L=ios/App/App/Assets.xcassets/SplashLogo.imageset
rm -rf $L && mkdir -p $L
# Explicit 1x/2x/3x renditions (an imageset without scales is left unassigned and not compiled).
sips -Z 400  assets/splash-logo.png --out $L/splash-logo.png    >/dev/null
sips -Z 800  assets/splash-logo.png --out $L/splash-logo@2x.png >/dev/null
sips -Z 1200 assets/splash-logo.png --out $L/splash-logo@3x.png >/dev/null
cat > $L/Contents.json <<'EOF'
{
  "images" : [
    { "idiom" : "universal", "filename" : "splash-logo.png",    "scale" : "1x" },
    { "idiom" : "universal", "filename" : "splash-logo@2x.png", "scale" : "2x" },
    { "idiom" : "universal", "filename" : "splash-logo@3x.png", "scale" : "3x" }
  ],
  "info" : { "version" : 1, "author" : "xcode" }
}
EOF
echo "launch screen applied"; ls -la $L
