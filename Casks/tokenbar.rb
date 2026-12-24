cask "tokenbar" do
  version "0.4.0"
  sha256 "95bba73f8553130466ad6ddeb3188bf2b6821dbb3b5fa104b20fd9f30774c33b"

  url "https://github.com/kakaxi3019/TokenBar/releases/download/v#{version}/TokenBar-macOS-universal.dmg"
  name "TokenBar"
  desc "Floating token monitor for Codex Desktop"
  homepage "https://github.com/kakaxi3019/TokenBar"

  depends_on macos: ">= :ventura"

  app "TokenBar.app"

  caveats <<~EOS
    This build is ad hoc signed and has not been notarized by Apple.
    Turn off Start with Codex in TokenBar before uninstalling.
  EOS
end
