# Private Homestead marketing captures

This is a Debug/Test-only lane, using the app's real views with local fictional Home Assistant input.
It has no publishing step. The capture-specific preview uses a reserved .invalid address, runs
no account setup, and uses the built-in mock history client. Do not copy a live preview credentials
file into this checkout. Do not check in screenshots, drafts, Apple device artwork, or result bundles.

| Input profile | Exact iOS 27.3 destination | Scenes |
| --- | --- | --- |
| `iphone-18-pro` | iPhone 18 Pro, portrait 1206×2622 | All five |
| `ipad-13-m5` | iPad Pro 13-inch (M5), landscape 2752×2064 | All five |
| `duo-outer` | iPhone Duo, closed portrait 1398×2034 | Welcome, Areas, Customize |
| `duo-inner` | iPhone Duo, unfolded landscape 2853×2007 | Dashboard, History |

The two Duo inputs are combined into one five-scene Duo gallery by the shared renderer. The inner
display's physical portrait pose produces native landscape pixels. The app's existing Welcome scene
takes dark appearance even for the light set. No image is resized or rotated to fit.

On an Apple Silicon Mac with Xcode and the iOS 27.3 runtime:

```bash
python3 -B -m unittest discover -s Scripts -p test_marketing_capture.py
Scripts/run_marketing_capture.sh ipad-13-m5 /path/to/private/captures dark
```

Omit the appearance for both. Set `HOMESTEAD_MARKETING_DERIVED_DATA` to a dedicated private cache
outside the repo to reuse compiled dependencies across the same source/Xcode/runtime. Each run
launches and cleans up only its own disposable simulator. The proof is the successful exact
`.xcresult` and the native PNGs plus `capture.json`, with file size and SHA-256.

## Xcode Cloud configuration

Use these four fixed manual test-only workflows, not a release workflow.
Use the **Homestead** scheme on this isolated branch only: Apple indexes that existing
name, and its branch-local scheme runs the same sole capture test as **Homestead Marketing
Capture** with archiving disabled. Do not merge this branch-local scheme override into main.
Use a Debug test action, Xcode/iOS 27.3, one exact destination per workflow, and
no automatic start, archive, distribution, post-actions, or public artifact upload. Set
`HOMESTEAD_MARKETING_CAPTURE=1` in each workflow, and pin the exact profile and appearance:

| Workflow name | `HOMESTEAD_MARKETING_PROFILE` | `HOMESTEAD_MARKETING_APPEARANCE` |
| --- | --- | --- |
| Marketing Matrix iPhone (Private) | `iphone-18-pro` | Omit (both) |
| Marketing Matrix iPad (Private) | `ipad-13-m5` | `dark` |
| Marketing Matrix Duo Folded (Private) | `duo-outer` | `dark` |
| Marketing Matrix Duo Unfolded (Private) | `duo-inner` | `dark` |

Do not set the iPhone appearance to the literal `both`; the XCTest runner requires
the variable to be absent when both appearances are requested. The pre-test hook
is inactive for every other workflow and action, and additionally requires
Xcode Cloud's `CI=TRUE` and exact `CI_BRANCH=arc/homestead-marketing-capture`.
It rejects any branch, name/profile, simulator, runtime, or appearance mismatch
before launching the native bridge.
The local contract suite exercises that guard with the hook's `--validate-only`
argument (no simulator process starts).

Download the exact private action's `.xcresult` and retrieve its tested commit and build UUID
from App Store Connect before importing it. Review the actual attachment; a successful build
without the five validated images is not evidence. Pass `--origin xcode-cloud-native` only
for a result retrieved from and verified against the private Apple action.

```bash
python3 ci_scripts/marketing_capture.py export /private/downloaded.xcresult /private/new-capture-directory \
  --sha TESTED_COMMIT --cloud-build-id APPLE_BUILD_UUID --origin xcode-cloud-native \
  --profile ipad-13-m5 --appearance dark
```

Use the portable renderer maintained separately from this app. Its automated publishing is not in scope.
