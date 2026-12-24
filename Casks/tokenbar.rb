cask "tokenbar" do
  version "0.4.1"
  sha256 "d27a15bcf013243c96a93cc63eb464c6e478e7864da815bb1281c9444246832c"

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
