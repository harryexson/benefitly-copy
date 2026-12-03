import { NextRequest, NextResponse } from "next/server";
import { createMatchOfferSchema } from "@benefitly/validation";
import { withUserContext } from "@/lib/database";
import { requireSession } from "@/lib/session";
import { withRouteErrorHandling } from "@/lib/api-errors";

export const dynamic = "force-dynamic";

// Records a sponsor's matching offer. The amount is a pledge the organizer honors, not a payment the
// platform collects, so the route only validates input and maps the database's authorization errors.
export const POST = withRouteErrorHandling(async function POST(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const session = await requireSession();
  if (!session) return NextResponse.json({ error: { code: "UNAUTHENTICATED", message: "Sign in required." } }, { status: 401 });

  const { id: campaignId } = await params;
  const parsed = createMatchOfferSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) {
    return NextResponse.json({ error: { code: "INVALID_BODY", message: parsed.error.message } }, { status: 400 });
  }

  try {
    const [[offer]] = await withUserContext(session.user.id, (tx) => [
      tx`select * from public.create_campaign_match_offer(${campaignId}, ${parsed.data.sponsorName}, ${parsed.data.capAmount}, ${parsed.data.endsAt ?? null})`,
    ]);
    return NextResponse.json({ data: offer }, { status: 201 });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Could not add the match";
    const forbidden = message.includes("not authorized");
    return NextResponse.json({ error: { code: forbidden ? "FORBIDDEN" : "MATCH_FAILED", message } }, { status: forbidden ? 403 : 400 });
  }
});
