defmodule KobaWeb.IconNamesTest do
  use ExUnit.Case, async: true

  @icons "deps/lucide/icons/*.svg" |> Path.wildcard() |> MapSet.new(&Path.basename(&1, ".svg"))

  # The names that the set does not have, each with its file. Tailwind cannot find a name that the
  # code makes from parts, so such a name is also missing.
  defp missing(text, file) do
    for [name] <- Regex.scan(~r/lucide-[\w-]*(?:\#\{)?/, text),
        "lucide-" <> icon = name,
        icon not in @icons,
        do: {file, name}
  end

  test "K27-AC1 the icon set has the icons of the warnings" do
    for icon <- ~w(circle-exclamation-point triangle-exclamation-point),
        do: assert(icon in @icons)
  end

  test "K27-AC2 the icon set has each icon of the code" do
    files = Enum.flat_map(~w(lib assets/js), &Path.wildcard("#{&1}/**/*"))
    texts = for file <- files, File.regular?(file), do: {File.read!(file), file}

    # Without a name, the comparison would prove nothing.
    assert Enum.any?(texts, fn {text, _} -> text =~ "lucide-check" end)
    assert Enum.flat_map(texts, fn {text, file} -> missing(text, file) end) == []
  end

  test "K27-AC3 a wrong name and a name from parts are missing, with their file" do
    text = ~S(<i class="lucide-user" /> <i class="lucide-circle-alert" /> "lucide-#{name}")

    assert missing(text, "lib/page.ex") == [
             {"lib/page.ex", "lucide-circle-alert"},
             {"lib/page.ex", "lucide-\#{"}
           ]

    # The start of the name is an icon, but the name is not complete.
    assert missing(~S("lucide-circle#{end}"), "a.js") == [{"a.js", "lucide-circle\#{"}]
  end
end
