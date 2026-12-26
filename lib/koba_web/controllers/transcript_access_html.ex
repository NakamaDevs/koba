defmodule KobaWeb.TranscriptAccessHTML do
  @moduledoc "The page for a request that cannot open the agent sessions."
  use KobaWeb, :html

  def refused(assigns) do
    ~H"""
    <Layouts.app flash={@flash}>
      <section id="sessions-refused" class="max-w-prose space-y-3">
        <h1 class="text-2xl font-semibold tracking-tight">
          Agent sessions open only on this computer
        </h1>
        <p class="text-muted-foreground">
          A session can have private text. Koba shows it only to a browser on the computer where
          Koba runs, at the address localhost.
        </p>
        <p class="text-muted-foreground">
          To also permit the persons of your Tailscale network, set
          <code>KOBA_TRANSCRIPT_ACCESS</code>
          to <code>person</code>
          in <code>mise.local.toml</code>, and start Koba again.
        </p>
      </section>
    </Layouts.app>
    """
  end
end
