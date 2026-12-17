# Distribution

AgentMac targets **Developer ID distribution outside the Mac App Store**. Controlling other apps through the Accessibility API is incompatible with App Sandbox, which the App Store requires.

Not done yet (needs your Apple Developer account):

1. Set your team, sign with a Developer ID Application certificate, keep hardened runtime on.
2. Archive: `xcodebuild -project AgentMac.xcodeproj -scheme AgentMac -configuration Release archive -archivePath AgentMac.xcarchive`
3. Export, then `xcrun notarytool submit <zip> --keychain-profile <profile> --wait` and `xcrun stapler staple AgentMac.app`.
4. Test first launch and every TCC prompt on a clean user account.

These steps have not been run. Review model licenses before bundling any weights; AgentMac bundles none.
