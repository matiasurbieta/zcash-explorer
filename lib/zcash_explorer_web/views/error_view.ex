defmodule ZcashExplorerWeb.ErrorView do
  @moduledoc """
  Pages2's error frames, inside the shell: the unknown page (404.html), the
  search refusals (invalid_input.html, key_refused.html) and, for any other
  status, error.html. JSON errors stay the status message.
  """
  use ZcashExplorerWeb, :view

  def template_not_found(template, assigns) do
    if Path.extname(template) == ".html",
      do: render("error.html", assigns),
      else: Phoenix.Controller.status_message_from_template(template)
  end

  @doc "An error page's H1, also its tab title: from the status, never from the URL."
  def heading(%Plug.Conn{status: 404}), do: "Not found"
  def heading(%Plug.Conn{status: 503}), do: "Not available"

  def heading(%Plug.Conn{status: status}),
    do: status |> Plug.Conn.Status.reason_phrase() |> String.capitalize()
end
