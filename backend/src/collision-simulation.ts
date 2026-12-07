import { z } from 'zod';

export const collisionSimulationRequestSchema = z.object({
  testUserIds: z.array(z.string().uuid()).min(1).max(2)
    .refine((userIds) => new Set(userIds).size === userIds.length),
  confirmRecipientsAreTestDevices: z.literal(true),
});
