defmodule KobaWeb.StateColorTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias Koba.Tickets.Finding
  alias KobaWeb.CoreComponents

  test "K3-AC7 each state has its own color" do
    classes =
      for state <- Finding.states() do
        html = render_component(&CoreComponents.state_badge/1, finding: %{state: state})
        [_, class] = Regex.run(~r/class="([^"]*)"/, html)
        class
      end

    assert length(Enum.uniq(classes)) == length(Finding.states())
  end

  test "K3-AC6 each wait has an icon that exists, above its text" do
    for wait <- Finding.waits() do
      html = render_component(&CoreComponents.wait_label/1, wait: wait, detail: nil)
      [_, icon] = Regex.run(~r/lucide-([a-z0-9-]+)/, html)
      assert File.exists?("deps/lucide/icons/#{icon}.svg")
      assert html =~ ~r/lucide-.*#{wait}/s
    end
  end
end
