import { NextRequest, NextResponse } from "next/server";
import { createFundraisingTeamSchema } from "@benefitly/validation";
import { withUserContext } from "@/lib/database";
import { requireSession } from "@/lib/session";
import { withRouteErrorHandling } from "@/lib/api-errors";

export const dynamic = "force-dynamic";

// Creates a peer-to-peer fundraising team. The database checks the caller owns the campaign or
// manages its organization, so this route only validates input and maps errors.
export const POST = withRouteErrorHandling(async function POST(request: NextRequest, { params }: { params: Promise<{ id: string }> }) {
  const session = await requireSession();
  if (!session) return NextResponse.json({ error: { code: "UNAUTHENTICATED", message: "Sign in required." } }, { status: 401 });

  const { id: campaignId } = await params;
  const parsed = createFundraisingTeamSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) {
    return NextResponse.json({ error: { code: "INVALID_BODY", message: parsed.error.message } }, { status: 400 });
  }

  try {
    const [[team]] = await withUserContext(session.user.id, (tx) => [
      tx`select * from public.create_fundraising_team(${campaignId}, ${parsed.data.name}, ${parsed.data.goalAmount ?? null})`,
    ]);
    return NextResponse.json({ data: team }, { status: 201 });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Could not create the team";
    const forbidden = message.includes("not authorized");
    return NextResponse.json({ error: { code: forbidden ? "FORBIDDEN" : "TEAM_FAILED", message } }, { status: forbidden ? 403 : 400 });
  }
});
