defmodule KobaWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use KobaWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  attr :work, :map, default: nil, doc: "the agents, from `KobaWeb.WorkHook`"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <header class="border-b">
      <div class="mx-auto flex h-14 max-w-6xl items-center justify-between px-4 sm:px-6">
        <nav class="flex min-w-0 items-center gap-4 overflow-x-auto text-sm sm:gap-6">
          <.link navigate={~p"/"} class="text-base font-semibold tracking-tight">Koba</.link>
          <.link
            :for={
              {name, path} <- [
                {"Home", ~p"/"},
                {"Repositories", ~p"/repositories"},
                {"Tickets", ~p"/tickets"},
                {"Plan", ~p"/plan"},
                {"Agents", ~p"/agents"},
                {"Sessions", ~p"/sessions"},
                {"Map", ~p"/map"},
                {"Tasks", ~p"/tasks"}
              ]
            }
            navigate={path}
            class="text-muted-foreground hover:text-foreground"
          >
            {name}
          </.link>
        </nav>
        <.theme_menu />
      </div>
    </header>

    <main class="mx-auto max-w-6xl space-y-6 px-4 py-8 sm:px-6">
      {render_slot(@inner_block)}
    </main>

    <.work_dialog :if={@work} work={@work} />
    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite" class="fixed top-4 right-4 z-50 w-80 space-y-2 sm:w-96">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title="We can't find the internet"
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Attempting to reconnect
        <.lucide name="lucide-refresh-cw" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title="Something went wrong!"
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        Attempting to reconnect
        <.lucide name="lucide-refresh-cw" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Selects the light, dark, or system theme.

  The script in root.html.heex applies the theme and keeps the selection.
  """
  def theme_menu(assigns) do
    ~H"""
    <.dropdown_menu id="theme-menu">
      <.dropdown_menu_trigger
        class={button_variant(%{variant: "ghost", size: "icon"})}
        aria-label="Select a theme"
      >
        <.lucide name="lucide-sun" class="dark:hidden" />
        <.lucide name="lucide-moon" class="hidden dark:block" />
      </.dropdown_menu_trigger>
      <.dropdown_menu_content align="end">
        <.dropdown_menu_item
          :for={theme <- ~w(light dark system)}
          value={theme}
          on-select={JS.dispatch("phx:set-theme", detail: %{theme: theme})}
        >
          {String.capitalize(theme)}
        </.dropdown_menu_item>
      </.dropdown_menu_content>
    </.dropdown_menu>
    """
  end
end
