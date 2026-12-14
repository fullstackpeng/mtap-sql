import { http } from '@/utils/http';

export function listManagedAnnouncements(params) { return http.get('/platform/announcements', { params }); }
export function createAnnouncement(payload) { return http.post('/platform/announcements', payload); }
export function updateAnnouncement(id, payload) { return http.patch(`/platform/announcements/${id}`, payload); }
export function publishAnnouncement(id, version) { return http.post(`/platform/announcements/${id}/publish`, { version }); }
export function withdrawAnnouncement(id, version) { return http.post(`/platform/announcements/${id}/withdraw`, { version }); }
export function getAnnouncementFeed() { return http.get('/platform/announcement-feed'); }
export function markAnnouncementRead(id) { return http.post(`/platform/announcement-feed/${id}/read`); }

export function getAnnouncementStats(id) { return http.get(`/platform/announcements/${id}/stats`); }

export function createAnnouncementExport(id) { return http.post(`/platform/announcements/${id}/exports`); }
export function getAnnouncementExport(jobId) { return http.get(`/platform/announcement-exports/${jobId}`); }
export function getAnnouncementEmailStats(id) { return http.get(`/platform/announcements/${id}/email-stats`); }

export function exportAnnouncementReads(id) { return http.get(`/platform/announcements/${id}/read-details`); }
export function cleanupAnnouncements() { return http.post('/platform/announcements/cleanup'); }

export function sendAnnouncementEmail(id) { return http.post(`/platform/announcements/${id}/send-email`); }
