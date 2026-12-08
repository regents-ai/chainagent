defmodule ChainagentWeb.PushHTML do
  @moduledoc """
  HEEx view for public push subscription opt-out confirmation pages.
  """

  use ChainagentWeb, :html

  def unsubscribe(assigns) do
    ~H"""
    <!doctype html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>{@title} · Chainagent</title>
        <style>
          body { font-family: system-ui, -apple-system, sans-serif; margin: 0; padding: 3rem 1.25rem; background: #fafaf9; color: #18181b; }
          main { max-width: 34rem; margin: 0 auto; padding: 2rem; border: 1px solid #e4e4e7; border-radius: 12px; background: #ffffff; }
          h1 { margin: 0 0 .75rem; font-size: 1.4rem; line-height: 1.25; }
          p { margin: 0 0 1.25rem; color: #52525b; line-height: 1.5; }
          a { color: #0f766e; font-weight: 500; text-decoration: none; }
        </style>
      </head>
      <body>
        <main>
          <h1>{@title}</h1>
          <p>{@body}</p>
          <a href="/">Back to Chainagent &rarr;</a>
        </main>
      </body>
    </html>
    """
  end
end
