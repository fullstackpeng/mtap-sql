import { http } from '@/utils/http';

export function listAnnouncements(tenantId) { return http.get(`/tenant/tenants/${tenantId}/announcements`); }
export function markAnnouncementRead(tenantId, sourceType, id) { return http.post(`/tenant/tenants/${tenantId}/announcements/${sourceType}/${id}/read`); }
export function listManagedAnnouncements(tenantId, params = {}) { return http.get(`/tenant/tenants/${tenantId}/announcement-admin`, { params }); }
export function createAnnouncement(tenantId, payload) { return http.post(`/tenant/tenants/${tenantId}/announcement-admin`, payload); }
export function updateAnnouncement(tenantId, id, payload) { return http.patch(`/tenant/tenants/${tenantId}/announcement-admin/${id}`, payload); }
export function publishAnnouncement(tenantId, id, version) { return http.post(`/tenant/tenants/${tenantId}/announcement-admin/${id}/publish`, { version }); }
export function withdrawAnnouncement(tenantId, id, version) { return http.post(`/tenant/tenants/${tenantId}/announcement-admin/${id}/withdraw`, { version }); }

export function exportAnnouncementReads(tenantId, id) { return http.get(`/tenant/tenants/${tenantId}/announcement-admin/${id}/read-details`); }
export function getAnnouncementStats(tenantId, id) { return http.get(`/tenant/tenants/${tenantId}/announcement-admin/${id}/stats`); }

export function createAnnouncementExport(tenantId, id) { return http.post(`/tenant/tenants/${tenantId}/announcement-admin/${id}/exports`); }
export function getAnnouncementExport(tenantId, jobId) { return http.get(`/tenant/tenants/${tenantId}/announcement-exports/${jobId}`); }
export function getAnnouncementEmailStats(tenantId, id) { return http.get(`/tenant/tenants/${tenantId}/announcement-admin/${id}/email-stats`); }

export function sendAnnouncementEmail(tenantId, id) { return http.post(`/tenant/tenants/${tenantId}/announcement-admin/${id}/send-email`); }
