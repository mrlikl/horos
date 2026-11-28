## Build instructions

### Prerequisites

1. macOS 26 or 27 on Apple Silicon, with Xcode 26 or 27 (the build is `arm64` only; see `ARCHS` in `Config.xcconfig`).
2. Homebrew build tools: `brew install cmake pkg-config git-lfs`, then `git lfs install`.
3. Patience: the first build compiles VTK, ITK, DCMTK, GDCM, OpenSSL and the JPEG 2000 codecs, which takes from about 20 minutes to over an hour. Later builds reuse them.

### Build

1. Clone the repository: `git clone https://github.com/horosproject/horos.git`
2. `git submodule update --init` (the build also does this; nested submodules are test suites and aren't needed)

### Option 1 (GUI)

1. Open `Horos.xcodeproj` in Xcode
2. Build (Command+B)

### Option 2 (terminal)

1. Go to the project root directory
2. `make ADHOC=1` (Debug) or `make ADHOC=1 CONFIG=Release`

`ADHOC=1` signs the app ad-hoc, for building without membership in the project's Apple development team. The app lands in `build/Build/Products/<Config>/Horos.app`.

## Testing

- `make macos-27-compatibility-check`: static checks for known macOS 26/27 regressions (textured window styles in any xib, toolbar image sizing, VTK render-window initialization, startup process scan).
- `test-data/smoke-test.sh [Horos.app] [DICOM files or folders]`: launches the built app against a throwaway database, checks that the DICOM listener answers a C-ECHO, imports the files, opens every study in a 2D viewer through XML-RPC and fails if the app exits or writes a crash report. Your own Horos preferences and database are not touched.
- `test-data/dicom-samples/download.sh` fetches small pinned DICOM fixtures; `test-data/make-phantom.py OUT_DIR` (needs `pydicom` and `numpy`) writes a synthetic 64-slice CT volume for checking MPR and 3D viewers.

## Continuous integration

`.github/workflows/build.yml` builds and smoke-tests every push and pull request, plus a weekly run, on GitHub's `macos-26` and `xcode-27` runner images, and on the newest Xcode installed on the image (betas included, allowed to fail). GitHub publishes runner images for the next Xcode as public previews around WWDC; adding that image to the matrix each June is how the next macOS break shows up before users hit it.

## Additional remarks

The project uses git submodules and depends on files that are in a zipped format.
The build process takes care of these dependencies, but you can invoke the steps manually:

- To unzip the binaries, you can build the target `Unzip Binaries`
- To initialize the submodules: `git submodule update --init`

For more information on this code, visit [horosproject.org](https://horosproject.org/get-involved/)
