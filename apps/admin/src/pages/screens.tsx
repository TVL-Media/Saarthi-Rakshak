import { useQuery } from '@tanstack/react-query';
import { Segmented } from 'antd';
import { useState, type ReactNode } from 'react';
import { api } from '../api';
import { EmptyState, ErrorState, LoadingState, SectionCard } from '../components/states';
import { CC_OUTCOME } from '../format';
import { AlertsBody } from './AlertsPage';
import { AuditBody } from './AuditPage';
import { DashboardBody } from './DashboardPage';
import { HistoryBody } from './HistoryPage';
import { LiveBody } from './LivePage';
import { CommunityBody, Phase2Stats, PlansBody, RakshakBody } from './Phase2Pages';
import { BookingsBody } from './Phase3Pages';
import { SafetyServicesBody } from './Phase4Pages';
import { SafetyIntegrationsBody } from './Phase4bPages';
import { CommandCentreAdminBody } from './CommandCentreAdminPage';
import { SafetyPlatformBody } from './PlatformPages';
import { SettingsBody } from './SettingsPage';
import { SupportBody } from './SupportPage';
import { TeamBody } from './TeamPage';
import { UsersBody } from './UsersPage';

// Step 6: each screen has its title and the empty states from the design. Data comes with each
// screen's own step (filters, stat cards and health are left out until then).

function Reports() {
  const charts: [string, string][] = [
    ['Sign-ups', 'Starts when the first user signs up.'],
    ['SOS and false alarms', 'Real SOS vs SOS cancelled during the countdown.'],
    ['Alert delivery rate', 'Share of SMS and push alerts delivered.'],
    ['Phones with problems', 'Phone models where the app was stopped or lost contact.'],
  ];
  return (
    <>
      <div className="sr-chart-grid">
        {charts.map(([title, text]) => (
          <SectionCard key={title} title={title}>
            <EmptyState icon="chart" title="No data yet" text={text} />
          </SectionCard>
        ))}
      </div>
      <CommandCentreReportCard />
      <Phase2Stats />
    </>
  );
}

interface CcReport {
  days: number;
  closed: number;
  outcomes: Record<string, number>;
  medianFirstActionMinutes: number | null;
}

/** Command Centre: how cases were closed and how fast staff first acted. Counts only. */
function CommandCentreReportCard() {
  const [days, setDays] = useState(7);
  const report = useQuery({
    queryKey: ['cc-report', days],
    queryFn: () => api<CcReport>(`/admin/dashboard/command-centre-report?days=${days}`),
  });
  return (
    <SectionCard title="Command Centre · how cases were closed">
      <div className="sr-filters">
        <Segmented
          value={days}
          onChange={(d) => setDays(Number(d))}
          options={[
            { value: 7, label: '7 days' },
            { value: 30, label: '30 days' },
            { value: 90, label: '90 days' },
          ]}
        />
      </div>
      {report.isPending ? (
        <LoadingState />
      ) : report.isError ? (
        <ErrorState onRetry={() => void report.refetch()} />
      ) : report.data.closed === 0 && report.data.medianFirstActionMinutes === null ? (
        <EmptyState
          icon="chart"
          title="No data yet"
          text="Appears once Command Centre staff start closing cases."
        />
      ) : (
        <div className="sr-status-list">
          <div className="sr-status-row">
            <span>Cases closed</span>
            <b>{report.data.closed}</b>
          </div>
          {Object.entries(report.data.outcomes).map(([k, n]) => (
            <div className="sr-status-row" key={k}>
              <span>{CC_OUTCOME[k] ?? k}</span>
              <b>{n}</b>
            </div>
          ))}
          <div className="sr-status-row">
            <span>Median time to first action</span>
            <b>
              {report.data.medianFirstActionMinutes === null
                ? '—'
                : `${report.data.medianFirstActionMinutes} min`}
            </b>
          </div>
        </div>
      )}
    </SectionCard>
  );
}

export interface Screen {
  path: string;
  menu: string;
  title: string;
  sub: string;
  /** An extra line under the subtitle. */
  note?: string;
  superOnly?: boolean;
  body?: () => ReactNode;
}

export const MAIN_SCREENS: Screen[] = [
  {
    path: '/',
    menu: 'Dashboard',
    title: 'Dashboard',
    sub: 'Noida pilot · updates live',
    body: DashboardBody,
  },
  { path: '/live', menu: 'Live SOS', title: 'Live SOS', sub: 'View only', body: LiveBody },
  { path: '/users', menu: 'Users', title: 'Users', sub: 'Search by phone number', body: UsersBody },
  {
    path: '/history',
    menu: 'SOS & Journey History',
    title: 'SOS & Journey History',
    sub: 'Read only · records cannot be edited or deleted',
    body: HistoryBody,
  },
  {
    path: '/alerts',
    menu: 'Alert Log',
    title: 'Alert Log',
    sub: 'Every SMS and push message, failed first',
    note: "Login OTPs are sent by Firebase and don't appear here.",
    body: AlertsBody,
  },
  {
    path: '/support',
    menu: 'Support Tickets',
    title: 'Support Tickets',
    sub: 'Problems reported by users from the app',
    body: SupportBody,
  },
  {
    path: '/community',
    menu: 'Community',
    title: 'Community moderation',
    sub: 'Approve, edit or reject safety reports before anyone sees them',
    body: CommunityBody,
  },
  {
    path: '/bookings',
    menu: 'Bookings',
    title: 'Bookings',
    sub: 'Book a Rakshak · quote, assign and follow each booking',
    body: BookingsBody,
  },
  {
    path: '/safety-services',
    menu: 'Safety Services',
    title: 'Safety Services',
    sub: 'Partners, support and legal requests, and reviewed guidance',
    body: SafetyServicesBody,
  },
  {
    path: '/safety-integrations',
    menu: 'Safety Integrations',
    title: 'Safety Integrations',
    sub: 'Schools, smart glasses, safety data, police handoff and family sessions',
    body: SafetyIntegrationsBody,
  },
  {
    path: '/safety-platform',
    menu: 'Family Safety',
    title: 'Family Safety Platform',
    sub: 'Safe Meetings, devices, website protection and AI safety checks',
    body: SafetyPlatformBody,
  },
  { path: '/reports', menu: 'Reports', title: 'Reports', sub: 'Pilot numbers', body: Reports },
];

// The Super Admin screens.
export const SUPER_ADMIN_SCREENS: Screen[] = [
  {
    path: '/settings',
    menu: 'Settings',
    title: 'Settings',
    sub: 'Super Admin only · every change is recorded in the audit log',
    superOnly: true,
    body: SettingsBody,
  },
  {
    path: '/team',
    menu: 'Admin Team',
    title: 'Admin Team',
    sub: 'Super Admin only',
    superOnly: true,
    body: TeamBody,
  },
  {
    path: '/command-centre',
    menu: 'Command Centre Access',
    title: 'Command Centre Access',
    sub: 'Super Admin only · who may sign in to the Command Centre website',
    superOnly: true,
    body: CommandCentreAdminBody,
  },
  {
    path: '/rakshak',
    menu: 'Rakshak Applications',
    title: 'Rakshak Applications',
    sub: 'Super Admin only · every view is recorded in the audit log',
    superOnly: true,
    body: RakshakBody,
  },
  {
    path: '/plans',
    menu: 'Plans & Subscriptions',
    title: 'Plans & Subscriptions',
    sub: 'Super Admin only · payments go through Google Play',
    superOnly: true,
    body: PlansBody,
  },
  {
    path: '/audit',
    menu: 'Audit Log',
    title: 'Audit Log',
    sub: 'Super Admin only · cannot be edited or deleted',
    superOnly: true,
    body: AuditBody,
  },
];
