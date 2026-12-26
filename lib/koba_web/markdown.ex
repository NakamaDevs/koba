defmodule KobaWeb.Markdown do
  @moduledoc """
  Shows the Markdown that an agent writes. The text is not safe: it can have parts of a ticket or
  of a page. So only the tags in `@tags` come through, and nothing loads from another server. See
  `docs/specs/k21-questions.md`.
  """

  @tags ~w(p br strong em del code pre ul ol li blockquote h1 h2 h3 h4 h5 h6 hr a) ++
          ~w(table thead tbody tr th td)

  @options [
    extension: [table: true, strikethrough: true, autolink: true],
    # A tag in the text is visible as text, so that no word goes away without a sign.
    render: [hardbreaks: true, escape: true],
    syntax_highlight: nil,
    sanitize: [
      tags: @tags,
      tag_attributes: %{"a" => ["href"], "ol" => ["start"]},
      generic_attributes: [],
      url_schemes: ["https"],
      url_relative: :deny,
      link_rel: "noopener noreferrer nofollow"
    ]
  ]

  @doc "Safe HTML for a text."
  def html(text) do
    case MDEx.to_html(text, @options) do
      {:ok, html} -> Phoenix.HTML.raw(html)
      {:error, _} -> Phoenix.HTML.html_escape(text)
    end
  end

  @doc "The words in one line, without the signs of Markdown."
  def plain(nil), do: ""

  def plain(text) do
    case MDEx.parse_document(text, Keyword.take(@options, [:extension])) do
      {:ok, document} -> document |> Enum.map_join(&words/1) |> one_line()
      {:error, _} -> one_line(text)
    end
  end

  defp words(%MDEx.Text{literal: text}), do: text
  defp words(%MDEx.Code{literal: text}), do: text
  defp words(%MDEx.HtmlInline{literal: text}), do: text
  defp words(%MDEx.HtmlBlock{literal: text}), do: " " <> text
  defp words(%MDEx.CodeBlock{literal: text}), do: " " <> text

  defp words(%kind{}) when kind in [MDEx.Strong, MDEx.Emph, MDEx.Link, MDEx.Strikethrough],
    do: ""

  defp words(_block), do: " "

  defp one_line(text), do: text |> String.split() |> Enum.join(" ")
end
