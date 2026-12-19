# Zen Gong — Local Xcode Deployment Guide

## Folder Structure
- `ZenGong/` -> Add to `ZenGong` (iOS App) target
- `ZenGongWidgetExtension/` -> Add to `ZenGongWidgetExtension` target
- `ZenGongWatch/` -> Add to `ZenGongWatch` (watchOS App) target
- `Shared/MeditationActivityAttributes.swift` -> Check **ZenGong** + **ZenGongWidgetExtension**
- `Shared/MeditationLiveIntents.swift` -> Check **ZenGong** + **ZenGongWidgetExtension**
- `Shared/ZenSyncManager.swift` -> Check **ZenGong** + **ZenGongWatch**

## Required Xcode Capabilities
1. **ZenGong (iOS App):** Background Modes (*Audio, AirPlay, and Picture in Picture*), HealthKit, Time Sensitive Notifications.
   - Info.plist: `NSSupportsLiveActivities = YES`, `NSHealthShareUsageDescription`, `NSHealthUpdateUsageDescription`.
2. **ZenGongWatch (watchOS App):** Background Modes (`WKBackgroundModes` -> `mindfulness`), HealthKit.
   - Info.plist: `NSHealthShareUsageDescription`, `NSHealthUpdateUsageDescription`.
