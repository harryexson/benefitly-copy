"use client";

import { useState } from "react";

// Shown only to the campaign's owner or organization managers. The API enforces the same rule, so
// hiding this panel is a convenience, not the access control.
export function OrganizerCampaignTools({ campaignId }: { campaignId: string }) {
  return (
    <section className="donate-panel" style={{ marginTop: 32, maxWidth: 640 }}>
      <h2 style={{ marginTop: 0 }}>Organizer tools</h2>
      <TeamForm campaignId={campaignId} />
      <MatchForm campaignId={campaignId} />
    </section>
  );
}

function TeamForm({ campaignId }: { campaignId: string }) {
  const [name, setName] = useState("");
  const [goal, setGoal] = useState("");
  const [status, setStatus] = useState<"idle" | "saving" | "saved" | "error">("idle");
  const [message, setMessage] = useState("");

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setStatus("saving");
    setMessage("");
    const goalAmount = goal ? Math.round(Number(goal) * 100) : undefined;
    const response = await fetch(`/api/campaigns/${campaignId}/teams`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ name, goalAmount }),
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) {
      setStatus("error");
      setMessage(body?.error?.message ?? "The team could not be created.");
      return;
    }
    setStatus("saved");
    setMessage(`Team "${name}" created. Supporters can now choose it when they donate.`);
    setName("");
    setGoal("");
  }

  return (
    <form onSubmit={onSubmit} style={{ marginBottom: 24 }}>
      <h3 style={{ marginBottom: 4 }}>Add a fundraising team</h3>
      <label htmlFor="team-name">Team name</label>
      <input id="team-name" required minLength={2} maxLength={80} value={name} onChange={(event) => setName(event.target.value)} />
      <label htmlFor="team-goal">Team goal in USD (optional)</label>
      <input id="team-goal" type="number" min={1} step={1} value={goal} onChange={(event) => setGoal(event.target.value)} />
      <button className="button small" type="submit" disabled={status === "saving"}>
        {status === "saving" ? "Saving…" : "Add team"}
      </button>
      {message && <p className="muted">{message}</p>}
    </form>
  );
}

function MatchForm({ campaignId }: { campaignId: string }) {
  const [sponsorName, setSponsorName] = useState("");
  const [cap, setCap] = useState("");
  const [endsAt, setEndsAt] = useState("");
  const [status, setStatus] = useState<"idle" | "saving" | "saved" | "error">("idle");
  const [message, setMessage] = useState("");

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setStatus("saving");
    setMessage("");
    const response = await fetch(`/api/campaigns/${campaignId}/match`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        sponsorName,
        capAmount: Math.round(Number(cap) * 100),
        endsAt: endsAt ? new Date(endsAt).toISOString() : undefined,
      }),
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) {
      setStatus("error");
      setMessage(body?.error?.message ?? "The matching offer could not be saved.");
      return;
    }
    setStatus("saved");
    setMessage(`Matching offer from ${sponsorName} saved. Gifts are matched up to its cap, and the organizer honors the match.`);
    setSponsorName("");
    setCap("");
    setEndsAt("");
  }

  return (
    <form onSubmit={onSubmit}>
      <h3 style={{ marginBottom: 4 }}>Add a matching gift</h3>
      <p className="muted" style={{ marginTop: 0 }}>
        A sponsor&apos;s pledge to match donations up to a cap. Benefitly does not move this money; the sponsor pays the organizer directly.
      </p>
      <label htmlFor="sponsor-name">Sponsor name</label>
      <input id="sponsor-name" required minLength={2} maxLength={120} value={sponsorName} onChange={(event) => setSponsorName(event.target.value)} />
      <label htmlFor="match-cap">Match cap in USD</label>
      <input id="match-cap" type="number" required min={1} step={1} value={cap} onChange={(event) => setCap(event.target.value)} />
      <label htmlFor="match-ends">Ends on (optional)</label>
      <input id="match-ends" type="datetime-local" value={endsAt} onChange={(event) => setEndsAt(event.target.value)} />
      <button className="button small" type="submit" disabled={status === "saving"}>
        {status === "saving" ? "Saving…" : "Add matching offer"}
      </button>
      {message && <p className="muted">{message}</p>}
    </form>
  );
}
