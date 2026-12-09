import { createConversationDailyOpeningRoute } from '@/lib/mobile-api/conversation-daily-opening-route'

export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'

export const GET = createConversationDailyOpeningRoute()
