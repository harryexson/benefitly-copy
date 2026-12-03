import Link from "next/link";
import { notFound } from "next/navigation";
import { SiteHeader } from "@/components/site-header";
import { SaveCampaignButton } from "@/components/save-campaign-button";
import { ShareCampaignButtons } from "@/components/share-campaign-buttons";
import { EmbedCodeBox } from "@/components/embed-code-box";
import { FeeTransparencyBanner } from "@/components/fee-transparency-banner";
import { getPublishedCampaignBySlug, listCampaignMatches, listCampaignMedia, listCampaignSupporters, listCampaignTeams, listCampaignUpdates } from "@/lib/campaigns";
import { OrganizerCampaignTools } from "@/components/organizer-campaign-tools";
import { mySavedCampaigns } from "@/lib/donor";
import { listCampaignEvents } from "@/lib/tickets";
import { requireSession } from "@/lib/session";
import { percentage } from "@benefitly/domain";

export const dynamic = "force-dynamic";

export default async function CampaignPage({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const campaign = await getPublishedCampaignBySlug(slug).catch(() => null);
  if (!campaign) notFound();

  const [media, updates, events, supporters, teams, matches] = await Promise.all([
    listCampaignMedia(campaign.id).catch(() => []),
    listCampaignUpdates(campaign.id).catch(() => []),
    listCampaignEvents(campaign.id).catch(() => []),
    listCampaignSupporters(campaign.id, 10).catch(() => []),
    listCampaignTeams(campaign.id).catch(() => []),
    listCampaignMatches(campaign.id).catch(() => []),
  ]);
  const funded = percentage(campaign.raised_amount, campaign.goal_amount);

  const session = await requireSession();
  const saved = session ? await mySavedCampaigns(session.user.id).catch(() => []) : [];
  const initiallySaved = saved.some((s) => s.campaign_id === campaign.id);
  return (
    <>
      <SiteHeader />
      <main className="campaign-page">
        <img className="campaign-hero-image" src={campaign.image ?? undefined} alt="" />
        <section>
          <p className="category">{campaign.category}</p>
          <h1>{campaign.title}</h1>
          <p className="lede">
            Organized by {campaign.organizer}
            {campaign.location ? ` in ${campaign.location}` : ""}
          </p>
          <div className="progress large">
            <span style={{ width: `${funded}%` }} />
          </div>
          <p className="amount">
            <strong>${(campaign.raised_amount / 100).toLocaleString()}</strong> raised of ${(campaign.goal_amount / 100).toLocaleString()}
          </p>
          <p>{campaign.supporter_count} people are supporting this fundraiser.</p>
          <p style={{ whiteSpace: "pre-wrap" }}>{campaign.story}</p>

          {matches.map((match) => {
            const matched = Math.min(match.matched_amount, match.cap_amount);
            return (
              <div key={match.sponsor_name} className="donate-panel" style={{ marginTop: 16, maxWidth: 640 }}>
                <h2 style={{ marginTop: 0 }}>Matching gift from {match.sponsor_name}</h2>
                <p>
                  Gifts are matched up to <strong>${(match.cap_amount / 100).toLocaleString()}</strong>.{" "}
                  <strong>${(matched / 100).toLocaleString()}</strong> matched so far.
                </p>
                {match.ends_at && <p className="muted">Match ends {new Date(match.ends_at).toLocaleDateString()}.</p>}
              </div>
            );
          })}

          {teams.length > 0 && (
            <div style={{ marginTop: 32 }}>
              <h2>Teams</h2>
              {teams.map((team) => {
                const teamFunded = team.goal_amount ? percentage(team.raised_amount, team.goal_amount) : null;
                return (
                  <div key={team.team_id} className="campaign-card" style={{ padding: 16, marginTop: 10 }}>
                    <h3 style={{ margin: "0 0 4px" }}>{team.team_name}</h3>
                    {teamFunded !== null && (
                      <div className="progress">
                        <span style={{ width: `${teamFunded}%` }} />
                      </div>
                    )}
                    <p className="muted">
                      ${(team.raised_amount / 100).toLocaleString()}
                      {team.goal_amount ? ` of $${(team.goal_amount / 100).toLocaleString()}` : ""} · {team.supporter_count}{" "}
                      {team.supporter_count === 1 ? "supporter" : "supporters"}
                    </p>
                  </div>
                );
              })}
            </div>
          )}

          {supporters.length > 0 && (
            <div style={{ marginTop: 32 }}>
              <h2>Recent supporters</h2>
              <ul style={{ listStyle: "none", padding: 0 }}>
                {supporters.map((supporter, index) => (
                  <li key={`${supporter.given_at}-${index}`} style={{ padding: "8px 0", borderBottom: "1px solid #e5e5ea" }}>
                    <strong>{supporter.display_name}</strong> gave ${(supporter.amount / 100).toLocaleString()}
                    {supporter.team_name ? ` for ${supporter.team_name}` : ""}
                    <span className="muted"> · {new Date(supporter.given_at).toLocaleDateString()}</span>
                  </li>
                ))}
              </ul>
            </div>
          )}

          {media.length > 1 && (
            <div className="filter-row" style={{ flexWrap: "wrap" }}>
              {media.slice(1).map((item) =>
                item.media_type === "video" ? (
                  <video key={item.id} src={item.storage_key} controls style={{ width: 220, height: 140, borderRadius: 10, objectFit: "cover" }} />
                ) : (
                  <img key={item.id} src={item.storage_key} alt={item.alt_text ?? ""} style={{ width: 220, height: 140, borderRadius: 10, objectFit: "cover" }} />
                ),
              )}
            </div>
          )}

          {events.length > 0 && (
            <div style={{ marginTop: 32 }}>
              <h2>Upcoming events</h2>
              {events.map((event) => (
                <div key={event.id} className="campaign-card" style={{ padding: 16, marginTop: 10 }}>
                  <h3 style={{ margin: "0 0 4px" }}>{event.title}</h3>
                  <p className="muted">
                    {new Date(event.starts_at).toLocaleString(undefined, { dateStyle: "full", timeStyle: "short" })}
                    {event.location ? ` · ${event.location}` : ""}
                  </p>
                  <Link className="button small" href={`/events/${event.id}/tickets`}>
                    Buy tickets
                  </Link>
                </div>
              ))}
            </div>
          )}

          {updates.length > 0 && (
            <div style={{ marginTop: 32 }}>
              <h2>Updates</h2>
              {updates.map((update) => (
                <div key={update.id} style={{ borderTop: "1px solid var(--line)", padding: "16px 0" }}>
                  <p className="muted">
                    {update.author_name ?? "Organizer"} · {new Date(update.created_at).toLocaleDateString()}
                  </p>
                  <p style={{ whiteSpace: "pre-wrap" }}>{update.body}</p>
                </div>
              ))}
            </div>
          )}
        </section>
        <aside className="donate-panel">
          <h2>Help this campaign</h2>
          <FeeTransparencyBanner compact />
          <a className="button" href={`/donate/${campaign.id}`}>
            Donate
          </a>
          <ShareCampaignButtons title={campaign.title} url={`${process.env.NEXT_PUBLIC_APP_URL || "https://benefitly-web.vercel.app"}/f/${campaign.slug}`} />
          {session?.user.id === campaign.owner_id && <OrganizerCampaignTools campaignId={campaign.id} />}
          <EmbedCodeBox
            title={campaign.title}
            embedUrl={`${process.env.NEXT_PUBLIC_APP_URL || "https://benefitly-web.vercel.app"}/f/${campaign.slug}/embed`}
          />
          <a className="share" href={`/f/${campaign.slug}/share`}>
            QR code &amp; NFC share kit
          </a>
          {session ? (
            <SaveCampaignButton campaignId={campaign.id} initiallySaved={initiallySaved} />
          ) : (
            <a className="share" href="/sign-in">
              Sign in to save
            </a>
          )}
          <a className="text-link" href={`/f/${campaign.slug}/report`} style={{ display: "block", marginTop: 16 }}>
            Report this campaign
          </a>
        </aside>
      </main>
    </>
  );
}
