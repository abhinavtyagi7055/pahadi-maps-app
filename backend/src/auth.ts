import type { NextFunction, Request, Response } from 'express';
import jwt from 'jsonwebtoken';
import { config } from './config.js';

export type UserRole = 'traveler' | 'helper';
export interface AuthenticatedRequest extends Request {
  user?: { id: string; role: UserRole };
}

export function createToken(user: { id: string; role: UserRole }): string {
  // Keep the token small; the user id and role are all the API needs here.
  return jwt.sign({ role: user.role }, config.JWT_SECRET, {
    subject: user.id,
    expiresIn: '12h',
    issuer: 'pahadi-maps',
    audience: 'pahadi-maps-mobile',
  });
}

export function requireAuth(
  request: AuthenticatedRequest,
  response: Response,
  next: NextFunction,
): void {
  const authorization = request.header('authorization');
  if (!authorization?.startsWith('Bearer ')) {
    response.status(401).json({ error: 'Authentication required' });
    return;
  }

  try {
    const claims = jwt.verify(authorization.slice(7), config.JWT_SECRET, {
      issuer: 'pahadi-maps',
      audience: 'pahadi-maps-mobile',
    });
    if (typeof claims === 'string' || !claims.sub ||
      (claims.role !== 'traveler' && claims.role !== 'helper')) {
      response.status(401).json({ error: 'Invalid authentication token' });
      return;
    }
    request.user = { id: claims.sub, role: claims.role };
    next();
  } catch {
    response.status(401).json({ error: 'Invalid or expired authentication token' });
  }
}
