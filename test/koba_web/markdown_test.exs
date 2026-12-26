defmodule KobaWeb.MarkdownTest do
  use ExUnit.Case, async: true

  alias KobaWeb.Markdown

  defp html(text), do: text |> Markdown.html() |> Phoenix.HTML.safe_to_string()

  defp find(text, selector),
    do: text |> html() |> LazyHTML.from_fragment() |> LazyHTML.query(selector)

  defp count(text, selector), do: text |> find(selector) |> Enum.count()

  test "K21-AC1 bold text, a list, code, a table, and a line break" do
    text =
      "**Bold** and `mix test`\nnext\n\n- one\n- two\n\n```sh\nmix a\n```\n\n| a |\n|---|\n| b |"

    assert find(text, "strong") |> LazyHTML.text() == "Bold"
    assert find(text, "p code") |> LazyHTML.text() == "mix test"
    assert find(text, "pre code") |> LazyHTML.text() == "mix a\n"
    assert {count(text, "li"), count(text, "br"), count(text, "td")} == {2, 1, 1}
    assert String.starts_with?(html(text), "<p><strong>")
  end

  test "K21-AC2 no element of the text itself, and nothing from another server" do
    text = """
    <script>alert(1)</script>

    <b onclick="alert(1)">Tag</b> ![A picture](https://evil.test/a.png) <img src=x onerror=y>

    [a](javascript:alert(1)) [b](data:text/html,x) [c](http://evil.test) [d](//evil.test) [e](lib/a.ex)
    [f](https://good.test/a?b=1)
    """

    assert count(text, "script, b, img, iframe, style, [onclick], [onerror], [style], [src]") == 0
    assert find(text, "a[href]") |> LazyHTML.attribute("href") == ["https://good.test/a?b=1"]
    assert find(text, "a[href]") |> LazyHTML.attribute("rel") == ["noopener noreferrer nofollow"]
    # The words stay, as text.
    assert text |> html() |> LazyHTML.from_fragment() |> LazyHTML.text() =~ "<b onclick="
  end

  test "K21-AC1 one line without the signs of Markdown for the lists" do
    text =
      "## Done\n\n**Bold** and `a_b`\nnext\n\n- one\n- [two](https://a.test)\n\n```\ncode\n```"

    assert Markdown.plain(text) == "Done Bold and a_b next one two code"
    assert Markdown.plain("a <b>x</b> & c") == "a <b>x</b> & c"
    assert Markdown.plain(nil) == ""
  end
end
