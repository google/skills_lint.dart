# typed: strict
# frozen_string_literal: true

# Generated from release/templates/skills_lint.rb.tmpl. To change it, edit the
# template and run `dart run bin/release.dart homebrew-formula` in release/.
class SkillsLint < Formula
  desc "Linter for AI agent skills (SKILL.md files)"
  homepage "https://github.com/google/skills_lint.dart"
  version "0.5.5"
  license "BSD-3-Clause"

  livecheck do
    url :stable
    regex(/^skills_lint-v?(\d+(?:\.\d+)+(?:\+\d+)?)$/i)
    strategy :github_latest
  end

  on_macos do
    depends_on macos: :sonoma

    on_arm do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-macos-arm64.tar.gz"
      sha256 "00dd721889a026d727086ea5ac2173dd3f3333c9e15e92dd662ad996276c0a1c"
    end
    on_intel do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-macos-x64.tar.gz"
      sha256 "2349a5d38aa8bc77b57af87d65d29aed9534d4f9b1a495d8da205307a3290663"
    end
  end

  on_linux do
    on_intel do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-linux-x64.tar.gz"
      sha256 "48e0277f79ad46244e4e17fdf135c37755e7169b0cbfe0965604c8a30f5c20d7"
    end
    on_arm do
      url "https://github.com/google/skills_lint.dart/releases/download/skills_lint-v#{version}/skills_lint-linux-arm64.tar.gz"
      sha256 "5a8a13519fbfcd6d6e0ea8a191bf8633cc233bd5585d1a638e357602df0e5957"
    end
  end

  def install
    # The archive holds LICENSE and one executable for this platform.
    bin.install Dir["skills_lint-*"].first => "skills_lint"
  end

  test do
    assert_equal version.to_s, shell_output("#{bin}/skills_lint --version").strip

    (testpath/"skills/my-skill/SKILL.md").write <<~MARKDOWN
      ---
      name: my-skill
      description: A minimal skill that the Homebrew formula test lints.
      ---

      # My skill

      Body.
    MARKDOWN
    assert_match "Skill is valid", shell_output("#{bin}/skills_lint -d #{testpath}/skills")
  end
end
