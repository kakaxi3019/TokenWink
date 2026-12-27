cask "tokenwink" do
  arch arm: "arm64", intel: "x86_64"

  version "0.7.0"
  sha256 arm:   "83071c62ea3eb05915ad7931c6f3d851bef066b283b63305e4f3f187504e35e5",
         intel: "30d91aee29d136dada5c9762e9c2e621fc1d66eb156ac98793992524476c5f59"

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
