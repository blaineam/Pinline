<p align="center">
  <a href="https://wemiller.com/apps/pinline/"><img src="docs/readme/icon.png" width="128" height="128" alt="Pinline's app icon"></a>
</p>

<h1 align="center">Pinline</h1>

<p align="center"><b>Pin the line. Win the match.</b></p>

<p align="center">
  <a href="https://apps.apple.com/app/id6772773442"><img src="docs/readme/app-store.png" height="44" alt="Get Pinline on the App Store"></a>&nbsp;
  <a href="https://wemiller.com/apps/pinline/"><img src="docs/readme/website.png" height="44" alt="See more on the website"></a>
</p>

<p align="center">
  <img src="docs/readme/hero.webp" width="100%" alt="Three Pinline screens: a target 21 yards away across a windy field, the menu, and the score of a finished match">
</p>

Archery looks simple. Pull, aim, let go. Then you're at full draw, your pretend arms are starting to shake, and you remember that you never checked the wind.

Pinline is one-on-one compound bow archery for iPhone and iPad. First to 30 points wins in a Classic match, and the loser usually wants another go.

## In your quiver

- **Five pins, no crosshair.** The sight has a pin each for 20, 30, 40, 50 and 60 yards. Read the distance, choose your pin and line it up.
- **Wind you can use.** Aim into the breeze and let it carry the arrow back to the middle. It feels great when it works.
- **Sway.** A quick release is forgiving. A long hold is precise, right up until it isn't.
- **Four ranges.** From an alpine meadow to a coastal bluff, each with its own light and weather.
- **Two kinds of target.** Olympic rings are there for everyone. The 3D animal targets show up only after a one-time adult age check.
- **One arrow each.** Trade shots inside iMessage, pass the phone across the couch, or find a match on Game Center.

## Free, with optional extras

Every mode and every target is free, and there are no ads and no tracking. Optional packs add bow finishes, vane colors and special ranges. You buy a pack once, and you can pick one to keep for free. An optional Player Won subscription opens every pack while you're subscribed.

## Get it

[Download Pinline from the App Store](https://apps.apple.com/app/id6772773442). It runs on iPhone and iPad with iOS or iPadOS 17 or later. Pass-and-play works offline.

## Build it yourself

You need a Mac with a current version of Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) to make the project file. Two more open-source projects have to sit next to Pinline, one of them in a folder called `_shared`:

```sh
mkdir archery-club && cd archery-club
git clone https://github.com/blaineam/Tether.git
git clone https://github.com/blaineam/ark.git _shared
git clone https://github.com/blaineam/Pinline.git
cd Pinline
brew install xcodegen
xcodegen generate
open Pinline.xcodeproj
```

Choose your own team under Signing, then press Run. [How Pinline works](docs/HOW-IT-WORKS.md) follows an arrow from your thumb to the target, by way of the code.

## Join the club

Bugs, ideas and pull requests are all welcome. [Open an issue](https://github.com/blaineam/Pinline/issues), or read [how to contribute](CONTRIBUTING.md) first. We keep things friendly here, and the [code of conduct](CODE_OF_CONDUCT.md) says how. For a security problem, please use **Report a vulnerability** on the Security tab.

## License

Pinline's code is free software under the [GNU AGPL, version 3 or later](LICENSE). Read it, learn from it, change it and share it, as long as you pass the same freedoms on.

The name, icon and artwork stay with Pinline, and [TRADEMARKS.md](TRADEMARKS.md) explains what that means for a fork. Parts made by other people keep [their own licenses](THIRD-PARTY-NOTICES.md).

<p align="center"><sub>Made by <a href="https://wemiller.com">Blaine Miller</a>, along with <a href="https://wemiller.com/apps/">a whole family of apps</a>.</sub></p>
