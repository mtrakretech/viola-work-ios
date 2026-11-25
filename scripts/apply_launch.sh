#!/bin/bash
# Installs the centred launch screen + logo image into the generated iOS project.
set -e
for f in ios/App/App/Assets.xcassets/Splash.imageset/*.png; do cp assets/splash.png "$f"; done
cp native/LaunchScreen.storyboard ios/App/App/Base.lproj/LaunchScreen.storyboard
L=ios/App/App/Assets.xcassets/SplashLogo.imageset
mkdir -p $L && cp assets/splash-logo.png $L/splash-logo.png
printf '{"images":[{"idiom":"universal","filename":"splash-logo.png"}],"info":{"version":1,"author":"xcode"}}' > $L/Contents.json
echo "launch screen applied"
