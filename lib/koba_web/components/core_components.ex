defmodule KobaWeb.CoreComponents do
  @moduledoc """
  The components that SaladUI does not have.

  Use a SaladUI component first. It is the LiveView port of shadcn/ui, and each
  page imports all of its components. See `docs/specs/k2-shadcn.md`.
  """
  use Phoenix.Component
  use SaladUI

  alias Phoenix.LiveView.JS

  @doc """
  Shows a flash message as a shadcn alert.

  ## Examples

      <.flash kind={:info} flash={@flash} />
  """
  attr :id, :string, doc: "the optional id of flash container"
  attr :flash, :map, default: %{}, doc: "the map of flash messages to display"
  attr :title, :string, default: nil
  attr :kind, :atom, values: [:info, :error], doc: "used for styling and flash lookup"
  attr :rest, :global, doc: "the arbitrary HTML attributes to add to the flash container"

  slot :inner_block, doc: "the optional inner block that renders the flash message"

  def flash(assigns) do
    assigns = assign_new(assigns, :id, fn -> "flash-#{assigns.kind}" end)

    ~H"""
    <div :if={msg = render_slot(@inner_block) || Phoenix.Flash.get(@flash, @kind)} id={@id} {@rest}>
      <.alert variant={if @kind == :error, do: "destructive", else: "default"} class="pr-12 shadow-lg">
        <.button
          type="button"
          variant="ghost"
          size="icon"
          class="absolute top-2 right-2 size-7"
          aria-label="Close"
          phx-click={JS.push("lv:clear-flash", value: %{key: @kind}) |> hide("##{@id}")}
        >
          <.icon name="hero-x-mark" class="size-4" />
        </.button>
        <.icon
          name={if @kind == :error, do: "hero-exclamation-circle", else: "hero-information-circle"}
          class="size-5"
        />
        <.alert_title :if={@title}>{@title}</.alert_title>
        <.alert_description>{msg}</.alert_description>
      </.alert>
    </div>
    """
  end

  @doc "Shows the state of a ticket. A filled badge waits for a person."
  attr :finding, :map, required: true

  def state_badge(assigns) do
    ~H"""
    <.badge data-state-badge variant={badge_variant(@finding)} class="whitespace-nowrap">
      {words(@finding.state)}
    </.badge>
    """
  end

  defp badge_variant(%{waiting_for: :person}), do: "default"
  defp badge_variant(%{state: :unknown}), do: "outline"
  defp badge_variant(_finding), do: "secondary"

  @doc "Changes a state name to text: `:waiting_answer` gives \"waiting answer\"."
  def words(nil), do: ""
  def words(name), do: name |> to_string() |> String.replace("_", " ")

  ## JS Commands

  def show(js \\ %JS{}, selector) do
    JS.show(js,
      to: selector,
      time: 300,
      transition: {"transition-all ease-out duration-300", "opacity-0", "opacity-100"}
    )
  end

  def hide(js \\ %JS{}, selector) do
    JS.hide(js,
      to: selector,
      time: 200,
      transition: {"transition-all ease-in duration-200", "opacity-100", "opacity-0"}
    )
  end
end
