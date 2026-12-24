defmodule KobaWeb.StylesheetTest do
  use ExUnit.Case, async: true

  # `mise run verify` builds the stylesheet before the tests.
  test "K2-AC5 the built stylesheet has the shadcn theme and component styles" do
    css = File.read!("priv/static/assets/css/app.css")

    assert css =~ "--primary-foreground:"
    assert css =~ ".bg-primary"
    assert css =~ ".text-muted-foreground"
    refute css =~ "daisyui"
  end
end
