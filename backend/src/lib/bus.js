/**
 * Lets services push to connected clients without importing Socket.IO.
 * realtime/index.js attaches the server; the Redis adapter carries it to every instance.
 */
let io = null;

export const attachIo = (server) => { io = server; };
export const emitToUser = (userId, event, payload) => io?.to(`user:${userId}`).emit(event, payload);
/** rooms: room:<id>, group:<id>, ticket:<id>. Membership is decided by the caller. */
export const emitTo = (channel, event, payload) => io?.to(channel).emit(event, payload);
export const emitAll = (event, payload) => io?.emit(event, payload);
/** Ids of the people who have this channel open right now, on every instance. */
export const peopleIn = async (channel) => [...new Set((await io?.in(channel).fetchSockets() ?? []).map((s) => String(s.data.userId)))];
/** Is the app of this person open with another sign-in than this one? */
export const openElsewhere = async (userId, sessionId) => Boolean((await io?.in(`user:${userId}`).except(`session:${sessionId}`).fetchSockets())?.length);
/** Steps other modules add to signing out, so that sign-in code does not need to know them. */
export const onLogout = [];
export const joinChannel = (userId, channel) => io?.in(`user:${userId}`).socketsJoin(channel);
export const leaveChannel = (userId, channel) => io?.in(`user:${userId}`).socketsLeave(channel);
export const closeChannel = (channel) => io?.in(channel).socketsLeave(channel);
export const emitPresence = (userId, payload) => io?.to(`presence:${userId}`).emit('presence:update', payload);
export const dropPresenceWatchers = (userId) => io?.in(`presence:${userId}`).socketsLeave(`presence:${userId}`);
export const disconnectUser = (userId) => io?.in(`user:${userId}`).disconnectSockets(true);
export const disconnectSession = (sessionId) => io?.in(`session:${sessionId}`).disconnectSockets(true);
