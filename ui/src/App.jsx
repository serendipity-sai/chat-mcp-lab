import { useCallback, useEffect, useState } from "react";

// nginx sends /api/user, /api/read and /api/write to the three Rust services.
async function api(path, method = "GET", body) {
  const res = await fetch(`/api${path}`, {
    method,
    headers: body && { "Content-Type": "application/json" },
    body: body && JSON.stringify(body),
  });
  if (!res.ok) throw new Error((await res.text()) || res.statusText);
  return res.status === 204 ? null : res.json();
}

export default function App() {
  const [users, setUsers] = useState([]);
  const [messages, setMessages] = useState([]);
  const [stats, setStats] = useState(null);
  const [selected, setSelected] = useState(null);
  const [text, setText] = useState("");
  const [newName, setNewName] = useState("");
  const [error, setError] = useState("");

  const refresh = useCallback(async () => {
    try {
      const [u, m, s] = await Promise.all([
        api("/user/users"),
        api("/read/messages"),
        api("/read/stats"),
      ]);
      setUsers(u);
      setMessages(m.reverse()); // the API returns newest first
      setStats(s);
      setError("");
    } catch (e) {
      setError(e.message);
    }
  }, []);

  useEffect(() => {
    refresh();
    const timer = setInterval(refresh, 3000);
    return () => clearInterval(timer);
  }, [refresh]);

  // Run a change, then reload. Returns false if it failed.
  async function change(...request) {
    try {
      await api(...request);
    } catch (e) {
      setError(e.message);
      return false;
    }
    await refresh();
    return true;
  }

  const me = users.find((u) => u.id === selected) ?? users[0];
  const myStats = stats?.per_user.find((u) => u.name === me?.name);

  async function send(e) {
    e.preventDefault();
    if (await change("/write/messages", "POST", { user_id: me.id, body: text })) setText("");
  }

  async function addUser(e) {
    e.preventDefault();
    if (await change("/user/users", "POST", { name: newName })) setNewName("");
  }

  function edit(message) {
    const body = window.prompt("Edit message", message.body);
    if (body) change(`/write/messages/${message.id}`, "PUT", { body });
  }

  return (
    <main>
      <header>
        <h1>Chat</h1>
        <label>
          You are{" "}
          <select value={me?.id ?? ""} onChange={(e) => setSelected(Number(e.target.value))}>
            {users.map((u) => (
              <option key={u.id} value={u.id}>{u.name}</option>
            ))}
          </select>
        </label>
        <button
          disabled={!myStats?.messages_unread}
          onClick={() => change("/write/messages/read", "POST", { user_id: me.id })}
        >
          Mark {myStats?.messages_unread ?? 0} as read
        </button>
      </header>

      {error && <p className="error" role="alert">{error}</p>}

      <ul className="messages">
        {messages.map((m) => (
          <li key={m.id} className={m.user_id === me?.id ? "mine" : ""}>
            <strong>{m.author}</strong> <time>{new Date(m.created_at).toLocaleTimeString()}</time>
            <p>{m.body}</p>
            <small>{m.read_by.length ? `Read by ${m.read_by.join(", ")}` : "Not read yet"}</small>
            {m.user_id === me?.id && (
              <span className="actions">
                <button onClick={() => edit(m)}>Edit</button>
                <button onClick={() => change(`/write/messages/${m.id}`, "DELETE")}>Delete</button>
              </span>
            )}
          </li>
        ))}
      </ul>

      <form onSubmit={send}>
        <input aria-label="Message" placeholder="Write a message" maxLength={2000} required
          value={text} onChange={(e) => setText(e.target.value)} />
        <button disabled={!me}>Send</button>
      </form>

      <footer>
        {stats && (
          <span>
            SQL rows: {stats.messages_rows} messages, {stats.users_rows} users,{" "}
            {stats.message_reads_rows} reads
          </span>
        )}
        <form onSubmit={addUser}>
          <input aria-label="New user name" placeholder="New user" maxLength={50} required
            value={newName} onChange={(e) => setNewName(e.target.value)} />
          <button>Add</button>
        </form>
      </footer>
    </main>
  );
}
