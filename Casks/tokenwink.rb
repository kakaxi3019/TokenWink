cask "tokenwink" do
  arch arm: "arm64", intel: "x86_64"

  version "0.7.2"
  sha256 arm:   "da10ce3e3799e9e3913dc9ec44cb6c1167e242fb3f0aaa89c1c14f2ddb573a2d",
         intel: "4688ef1a024a9c83d4d03681d751f18395ecfa32b872c4b56711ec645073dcab"

  url "https://github.com/kakaxi3019/TokenWink/releases/download/v#{version}/TokenWink-#{arch}.dmg"
  name "TokenWink"
  desc "Floating token monitor for Codex Desktop"
  homepage "https://github.com/kakaxi3019/TokenWink"

  depends_on macos: ">= :ventura"

  app "TokenWink.app"

  caveats <<~EOS
    This build is ad hoc signed and has not been notarized by Apple.
    Turn off Start with Codex in TokenWink before uninstalling.
  EOS
end
