<img src="SelphyPrints/Assets.xcassets/AppIcon.appiconset/icon-256.png" width="128" alt="">

# 1015 Prints

A Mac app that prints photos on the Canon SELPHY CP1500. Drop your photos, pick a layout, print.

- **Layouts:** borderless, with a border, grids, photo booth strips, Polaroid style and passport photos, with cut marks if you want to cut them apart
- **Shuffle:** several collages from the same photos, which you can rearrange by dragging
- **Crop and captions:** faces stay in the picture, text goes below it or on it
- **Honest color:** the app says what happens to your colors and changes nothing behind your back
- **Queue:** many sheets in a row, and a photo counts as printed only when the sheet is done
- **Save as image:** every layout as JPG or PNG

Your photos stay on your Mac. The app talks to the printer in your own network, and once a day it asks [1015.fabiojock.com](https://1015.fabiojock.com) for the newest version number. You can turn that off in the settings.

## What you need

- A Canon SELPHY CP1500 in the same Wi-Fi as your Mac, with postcard size paper (10×15). Other SELPHY models are not supported.
- macOS 15 or later. The app is made and tested on macOS 26 with Apple silicon. It is built for macOS 15 and for Intel Macs too, but nobody has tried it on a real one yet. If you do, please tell me how it went.

## Opening it the first time

The app is not notarized by Apple, so macOS stops it once:

1. Move **1015 Prints** to your Applications folder and open it. macOS says that it cannot check the app. Click **Done**, not **Move to Trash**.
2. Open **System Settings → Privacy & Security** and scroll down to **Security**.
3. Click **Open Anyway**. Your Mac asks once more: click **Open Anyway** again, not **Move to Trash**, and enter your password.

When the app asks to find devices on your local network, allow it. It needs that to ask the printer for its status.

## The color profile

The print preview, the warning about unprintable colors and two of the three print profiles use the free CP1500 profile by farbenwerk. It is not part of this app and may not be passed on with it. [Download it from farbenwerk](https://www.farbenwerk.com/en/blogs/news/canon-selphy-cp1500-icc-profile) and choose the file once in the Color tab. Everything else works without it, fine-tuning too.

## Building it yourself

You need Xcode 26. Open `SelphyPrints.xcodeproj` and press Run. That gives you “1015 Prints Beta” with a pink icon and its own projects, so it never gets in the way of the app you downloaded. For the normal app use the Terminal:

```sh
xcodebuild -project SelphyPrints.xcodeproj -scheme SelphyPrints -configuration Release -derivedDataPath ~/Library/Developer/Xcode/DerivedData/SelphyPrints build
cd Kern && swift test
```

| Folder | What is in it |
|---|---|
| `SelphyPrints` | the app and its windows |
| `Kern/Sources/SelphyCore` | projects, layouts, color and the finished sheet |
| `Kern/Sources/SelphyPrinting` | the queue, the printer and its status |
| `Kern/Sources/CPrintQueue` | the part in C that talks to the print system |

The app was once called Selphy Prints. Some folders and names in the code still say so.

## Thank you

The part that talks to the printer is based on [selphyC1500print](https://github.com/mik12358/selphyC1500print) by Michele Spinolo, used under the MIT License. See [LICENSES](LICENSES/selphyC1500print.txt).

## License

The code is free to use under the [MIT License](LICENSE). The name “1015 Prints” and the app icon are not part of that license: © 2026–2027 Fabio Jock, all rights reserved. If you publish your own version, please give it its own name and icon.

Canon and SELPHY are trademarks of Canon Inc. 1015 Prints is not affiliated with Canon.
