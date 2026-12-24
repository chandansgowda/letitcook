class Away < Formula
  desc "Leave your Mac working, locked and dark while AI agents keep going"
  homepage "https://github.com/chandansgowda/away"
  license "MIT"
  head "https://github.com/chandansgowda/away.git", branch: "main"

  depends_on macos: :sonoma

  def install
    system "./build.sh", "release"
    prefix.install Dir[".build/**/Away.app"].reject { |app| File.symlink?(app) }.first => "Away.app"
    bin.install_symlink prefix/"Away.app/Contents/MacOS/away"
  end

  def caveats
    <<~EOS
      Before the first use, and again after every update, run:
        away setup

      It asks for the Accessibility permission, which away needs to block the
      keyboard and mouse while your Mac is locked.
    EOS
  end

  test do
    assert_match "away --apple-lock", shell_output("#{bin}/away --help")
  end
end
