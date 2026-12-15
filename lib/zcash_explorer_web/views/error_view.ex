defmodule ZcashExplorerWeb.ErrorView do
  use ZcashExplorerWeb, :view

  # If you want to customize a particular status code
  # for a certain format, you may uncomment below.
  # def render("500.html", _assigns) do
  #   "Internal Server Error"
  # end

  # By default, Phoenix returns the status message from
  # the template name. For example, "404.html" becomes
  # "Not Found".
  def template_not_found(template, _assigns) do
    Phoenix.Controller.status_message_from_template(template)
  end

  def render("invalid_input.html", _assigns) do
    "Invalid input"
  end

  # Search refuses keys before any RPC. Only what is true goes here: nginx
  # still logs the request line, so nothing claims the key was never stored.
  def render("key_refused.html", %{kind: :viewing}) do
    "This looks like a viewing key. Search does not take keys, so it was not sent to the node."
  end

  def render("key_refused.html", %{kind: :spending}) do
    "This looks like a spending key. Search does not take keys, so it was not sent to the node. Do not share it."
  end

  def render("404.html", _assigns) do
    "Not Found"
  end
end
