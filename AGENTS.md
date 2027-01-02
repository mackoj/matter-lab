# Agent notes

Matter Lab is an app that tries [swift-matter](https://github.com/mackoj/swift-matter) on real devices. It is a test
bench: when something is awkward here, the library should change, so open an issue there rather than work around it.

- Logic and views are in `Sources/LabFeature`; `App/` stays empty of both.
- `swift test` after each change, and `scripts/ui-test.sh` when a view or discovery changes.
- Change `project.yml`, then run `xcodegen generate`. Never edit the project.
- Format with the Swift 6.3 toolchain: `swiftly run swift-format format --in-place --parallel --recursive App Sources Tests UITests Package.swift +6.3`.
- The log and the exported report never hold a setup code, a key, a serial number or a network address.
- The names of clusters, attributes and device types come from swift-matter's `MatterClusters`. A missing name is an issue there.
