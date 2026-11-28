import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import {
  Alert,
  Button,
  Form,
  Input,
  InputNumber,
  Segmented,
  Select,
  Space,
  Statistic,
  Table,
  Tag,
} from 'antd';
import { useState } from 'react';
import { api, ApiError, post } from '../api';
import { useMe } from '../auth/session';
import { EmptyState, ErrorState, LoadingState, SectionCard } from '../components/states';

// Family safety platform screen: Safe Meetings and device counts, website protection lists,
// the AI safety checks (rules), and which outside services are set up.
// Counts only. No message text, locations, meeting places or app names are ever shown here.
// Every view and action is written to the audit log by the server.

interface QueueRow {
  id: string;
  kind: string;
  band: string;
  riskScore: number;
  confidence: string;
  status: string;
  rules: string[];
  createdAt: string;
}
interface TestRow {
  id: string;
  text: string;
  expectedKind: string | null;
  expectedBand: string;
  note: string | null;
}
type Tab = 'overview' | 'web' | 'ai' | 'services';

const errorText = (e: unknown) =>
  e instanceof ApiError
    ? (e.serverMessage ?? 'Something went wrong. Please try again.')
    : 'Something went wrong. Please try again.';

interface Summary {
  meetings: { scheduled: number; checkedIn: number; missed: number; cancelled: number };
  devices: {
    paired: number;
    revoked: number;
    android: number;
    ios: number;
    offline: number;
    permissionsOff: Record<string, number>;
  };
  integrations: { key: string; label: string; configured: boolean; needs: string }[];
}

export function SafetyPlatformBody() {
  const [tab, setTab] = useState<Tab>('overview');
  const me = useMe();
  const isSuper = me.data?.role === 'super_admin';
  return (
    <>
      <div className="sr-filters">
        <Segmented
          value={tab}
          onChange={(v) => setTab(v as Tab)}
          options={[
            { value: 'overview', label: 'Overview' },
            { value: 'web', label: 'Website protection' },
            { value: 'ai', label: 'AI safety checks' },
            { value: 'services', label: 'Outside services' },
          ]}
        />
      </div>
      <Alert
        type="info"
        showIcon
        style={{ marginBottom: 16 }}
        message="Counts only. Message text, locations, meeting places and app names are never shown here. Results are signals for a person to review, not proof. Every view and action is written to the audit log."
      />
      {tab === 'overview' && <Overview />}
      {tab === 'web' && <Web isSuper={isSuper} />}
      {tab === 'ai' && <Ai isSuper={isSuper} />}
      {tab === 'services' && <Services />}
    </>
  );
}

function useSummary() {
  return useQuery({
    queryKey: ['p5-summary'],
    queryFn: () => api<Summary>('/admin/phase5/summary'),
  });
}

function Overview() {
  const q = useSummary();
  if (q.isPending) return <LoadingState />;
  if (q.isError) return <ErrorState onRetry={() => void q.refetch()} />;
  const { meetings: m, devices: d } = q.data;
  const nothing = m.scheduled + m.checkedIn + m.missed + m.cancelled + d.paired + d.revoked === 0;
  if (nothing) {
    return (
      <EmptyState
        icon="inbox"
        title="Nothing yet"
        text="Safe Meetings and paired devices appear here as counts once people start using them."
      />
    );
  }
  return (
    <>
      <SectionCard title="Safe Meetings">
        <Space size={32} wrap>
          <Statistic title="Upcoming" value={m.scheduled} />
          <Statistic title="Checked in" value={m.checkedIn} />
          <Statistic title="Missed check-in" value={m.missed} />
          <Statistic title="Cancelled" value={m.cancelled} />
        </Space>
      </SectionCard>
      <SectionCard title="Paired child devices">
        <Space size={32} wrap>
          <Statistic title="Paired" value={d.paired} />
          <Statistic title="Android" value={d.android} />
          <Statistic title="iPhone" value={d.ios} />
          <Statistic title="Not seen for a while" value={d.offline} />
          <Statistic title="Removed" value={d.revoked} />
        </Space>
        {Object.keys(d.permissionsOff).length > 0 && (
          <Table
            className="sr-table"
            style={{ marginTop: 16 }}
            rowKey="permission"
            pagination={false}
            dataSource={Object.entries(d.permissionsOff).map(([permission, n]) => ({
              permission,
              n,
            }))}
            columns={[
              { title: 'Permission turned off', dataIndex: 'permission', key: 'p' },
              { title: 'Devices', dataIndex: 'n', key: 'n' },
            ]}
          />
        )}
      </SectionCard>
    </>
  );
}

function Web({ isSuper }: { isSuper: boolean }) {
  const qc = useQueryClient();
  const rules = useQuery({
    queryKey: ['p5-web-rules'],
    queryFn: () =>
      api<{ items: { id: string; domain: string; createdAt: string }[] }>(
        '/admin/phase5/web/rules',
      ),
  });
  const ind = useQuery({
    queryKey: ['p5-web-ind'],
    queryFn: () =>
      api<{
        total: number;
        feed: { configured: boolean; name: string | null };
        items: {
          id: string;
          indicator: string;
          category: string;
          confidence: number;
          source: string;
          expiresAt: string | null;
        }[];
      }>('/admin/phase5/web/indicators'),
  });
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [ruleForm] = Form.useForm<{ domain: string }>();
  const [indForm] = Form.useForm<{
    indicator: string;
    category: string;
    confidence: number;
    expiresInDays: number;
  }>();
  const refresh = () => {
    void qc.invalidateQueries({ queryKey: ['p5-web-rules'] });
    void qc.invalidateQueries({ queryKey: ['p5-web-ind'] });
  };
  const run = async (fn: () => Promise<unknown>) => {
    setError(null);
    setNote(null);
    try {
      await fn();
      refresh();
    } catch (e) {
      setError(errorText(e));
    }
  };
  const sync = useMutation({
    mutationFn: () =>
      post<{ ok: boolean; reason?: string; added?: number }>('/admin/phase5/web/feed/sync'),
    onSuccess: (r) => {
      setNote(
        r.ok
          ? `Threat list updated (${r.added ?? 0} added).`
          : r.reason === 'not_configured'
            ? 'No threat feed is set up yet.'
            : 'The threat feed could not be read. Try again later.',
      );
      refresh();
    },
    onError: (e) => setError(errorText(e)),
  });
  return (
    <>
      {error && <Alert type="error" showIcon style={{ marginBottom: 12 }} message={error} />}
      {note && <Alert type="info" showIcon style={{ marginBottom: 12 }} message={note} />}
      <SectionCard title="Websites blocked for every child">
        {isSuper && (
          <Form
            form={ruleForm}
            layout="inline"
            style={{ marginBottom: 12 }}
            onFinish={(v) =>
              void run(async () => {
                await post('/admin/phase5/web/rules', v);
                ruleForm.resetFields();
              })
            }
          >
            <Form.Item
              name="domain"
              rules={[{ required: true, message: 'Enter a website address' }]}
            >
              <Input placeholder="example.com" style={{ width: 260 }} />
            </Form.Item>
            <Button type="primary" htmlType="submit">
              Block
            </Button>
          </Form>
        )}
        {rules.isPending ? (
          <LoadingState />
        ) : rules.isError ? (
          <ErrorState onRetry={() => void rules.refetch()} />
        ) : rules.data.items.length === 0 ? (
          <EmptyState
            icon="inbox"
            title="No websites blocked"
            text="Parents can still block websites for their own child."
          />
        ) : (
          <Table
            className="sr-table"
            rowKey="id"
            pagination={false}
            dataSource={rules.data.items}
            columns={[
              { title: 'Website', dataIndex: 'domain', key: 'd' },
              {
                title: 'Added',
                dataIndex: 'createdAt',
                key: 'c',
                render: (v: string) => new Date(v).toLocaleString(),
              },
              ...(isSuper
                ? [
                    {
                      title: '',
                      key: 'x',
                      render: (_: unknown, r: { id: string }) => (
                        <Button
                          size="small"
                          onClick={() =>
                            void run(() =>
                              api(`/admin/phase5/web/rules/${r.id}`, { method: 'DELETE' }),
                            )
                          }
                        >
                          Remove
                        </Button>
                      ),
                    },
                  ]
                : []),
            ]}
          />
        )}
      </SectionCard>
      <SectionCard title="Harmful website list (threat indicators)">
        <Space style={{ marginBottom: 12 }} wrap>
          <Tag color={ind.data?.feed.configured ? 'green' : 'default'}>
            {ind.data?.feed.configured
              ? `Feed: ${ind.data.feed.name ?? 'set up'}`
              : 'No feed set up yet'}
          </Tag>
          <span>{ind.data?.total ?? 0} listed</span>
          {isSuper && (
            <Button loading={sync.isPending} onClick={() => sync.mutate()}>
              Update from feed
            </Button>
          )}
        </Space>
        {isSuper && (
          <Form
            form={indForm}
            layout="inline"
            style={{ marginBottom: 12, rowGap: 8 }}
            initialValues={{ category: 'phishing', confidence: 80, expiresInDays: 90 }}
            onFinish={(v) =>
              void run(async () => {
                await post('/admin/phase5/web/indicators', v);
                indForm.resetFields();
              })
            }
          >
            <Form.Item
              name="indicator"
              rules={[{ required: true, message: 'Enter a website address' }]}
            >
              <Input placeholder="bad-site.example" style={{ width: 220 }} />
            </Form.Item>
            <Form.Item name="category">
              <Select
                style={{ width: 140 }}
                options={['phishing', 'malware', 'scam', 'adult', 'gambling', 'other'].map((v) => ({
                  value: v,
                  label: v,
                }))}
              />
            </Form.Item>
            <Form.Item name="confidence" label="Sure %">
              <InputNumber min={1} max={100} />
            </Form.Item>
            <Form.Item name="expiresInDays" label="Days">
              <InputNumber min={1} max={365} />
            </Form.Item>
            <Button type="primary" htmlType="submit">
              Add
            </Button>
          </Form>
        )}
        {ind.isPending ? (
          <LoadingState />
        ) : ind.isError ? (
          <ErrorState onRetry={() => void ind.refetch()} />
        ) : ind.data.items.length === 0 ? (
          <EmptyState
            icon="inbox"
            title="Nothing listed"
            text="Websites appear here when added by hand or from a feed."
          />
        ) : (
          <Table
            className="sr-table"
            rowKey="id"
            pagination={{ pageSize: 20 }}
            dataSource={ind.data.items}
            columns={[
              { title: 'Website', dataIndex: 'indicator', key: 'i' },
              { title: 'Type', dataIndex: 'category', key: 'c' },
              { title: 'Sure %', dataIndex: 'confidence', key: 'n' },
              { title: 'From', dataIndex: 'source', key: 's' },
              {
                title: 'Expires',
                dataIndex: 'expiresAt',
                key: 'e',
                render: (v: string | null) => (v ? new Date(v).toLocaleDateString() : '—'),
              },
            ]}
          />
        )}
      </SectionCard>
    </>
  );
}

function Ai({ isSuper }: { isSuper: boolean }) {
  const qc = useQueryClient();
  const stats = useQuery({
    queryKey: ['p5-ai-stats'],
    queryFn: () =>
      api<{
        modelVersion: string;
        thresholds: { moderateAt: number; highAt: number; criticalAt: number };
        byBand: Record<string, number>;
        byKind: Record<string, number>;
        feedback: { correct: number; falsePositive: number; missed: number };
        falsePositiveRate: number | null;
      }>('/admin/phase5/ai/stats'),
  });
  const queue = useQuery({
    queryKey: ['p5-ai-queue'],
    queryFn: () => api<{ items: QueueRow[] }>('/admin/phase5/ai/queue'),
  });
  const tests = useQuery({
    queryKey: ['p5-ai-tests'],
    queryFn: () => api<{ items: TestRow[] }>('/admin/phase5/ai/tests'),
  });
  const [result, setResult] = useState<{
    total: number;
    passed: number;
    failed: number;
    results: { id: string; passed: boolean; problem?: string; text: string }[];
  } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [form] = Form.useForm<{ text: string; expectedKind?: string; expectedBand: string }>();
  const run = async (fn: () => Promise<unknown>, keys: string[]) => {
    setError(null);
    try {
      await fn();
      keys.forEach((k) => void qc.invalidateQueries({ queryKey: [k] }));
    } catch (e) {
      setError(errorText(e));
    }
  };
  return (
    <>
      {error && <Alert type="error" showIcon style={{ marginBottom: 12 }} message={error} />}
      <SectionCard title="How the checks are doing">
        {stats.isPending ? (
          <LoadingState />
        ) : stats.isError ? (
          <ErrorState onRetry={() => void stats.refetch()} />
        ) : (
          <Space size={32} wrap>
            <Statistic title="Rule set" value={stats.data.modelVersion} />
            <Statistic title="Moderate from" value={stats.data.thresholds.moderateAt} />
            <Statistic title="High from" value={stats.data.thresholds.highAt} />
            <Statistic title="Critical from" value={stats.data.thresholds.criticalAt} />
            <Statistic title="Marked correct" value={stats.data.feedback.correct} />
            <Statistic title="Marked wrong" value={stats.data.feedback.falsePositive} />
            <Statistic
              title="False alarm rate"
              value={
                stats.data.falsePositiveRate === null ? '—' : `${stats.data.falsePositiveRate}%`
              }
            />
          </Space>
        )}
      </SectionCard>
      <SectionCard title="High and Critical results to review (no message text)">
        {queue.isPending ? (
          <LoadingState />
        ) : queue.isError ? (
          <ErrorState onRetry={() => void queue.refetch()} />
        ) : queue.data.items.length === 0 ? (
          <EmptyState
            icon="inbox"
            title="Nothing to review"
            text="High and Critical results appear here without the message. Thresholds are in Settings."
          />
        ) : (
          <Table<QueueRow>
            className="sr-table"
            rowKey="id"
            pagination={{ pageSize: 20 }}
            dataSource={queue.data.items}
            columns={[
              {
                title: 'When',
                dataIndex: 'createdAt',
                key: 'w',
                render: (v: string) => new Date(v).toLocaleString(),
              },
              { title: 'Kind', dataIndex: 'kind', key: 'k' },
              {
                title: 'Level',
                dataIndex: 'band',
                key: 'b',
                render: (v: string) => <Tag color={v === 'critical' ? 'red' : 'orange'}>{v}</Tag>,
              },
              { title: 'Score', dataIndex: 'riskScore', key: 's' },
              { title: 'Why', key: 'r', render: (_: unknown, r: QueueRow) => r.rules.join(', ') },
              { title: 'Status', dataIndex: 'status', key: 'st' },
              {
                title: '',
                key: 'a',
                render: (_: unknown, r: QueueRow) => (
                  <Space>
                    <Button
                      size="small"
                      onClick={() =>
                        void run(
                          () =>
                            post(`/admin/phase5/ai/queue/${r.id}/review`, { status: 'reviewed' }),
                          ['p5-ai-queue'],
                        )
                      }
                    >
                      Reviewed
                    </Button>
                    <Button
                      size="small"
                      onClick={() =>
                        void run(
                          () =>
                            post(`/admin/phase5/ai/queue/${r.id}/review`, {
                              status: 'false_positive',
                            }),
                          ['p5-ai-queue', 'p5-ai-stats'],
                        )
                      }
                    >
                      False alarm
                    </Button>
                  </Space>
                ),
              },
            ]}
          />
        )}
      </SectionCard>
      <SectionCard title="Test cases">
        <Space style={{ marginBottom: 12 }}>
          <Button
            type="primary"
            onClick={() =>
              void run(async () => setResult(await post('/admin/phase5/ai/tests/run')), [])
            }
          >
            Run all tests
          </Button>
          {result && (
            <span>
              {result.passed} of {result.total} passed
              {result.failed > 0 ? ` · ${result.failed} need a look` : ''}
            </span>
          )}
        </Space>
        {isSuper && (
          <Form
            form={form}
            layout="vertical"
            initialValues={{ expectedBand: 'low' }}
            onFinish={(v) =>
              void run(async () => {
                await post('/admin/phase5/ai/tests', {
                  ...v,
                  expectedKind: v.expectedKind || null,
                });
                form.resetFields();
              }, ['p5-ai-tests'])
            }
          >
            <Form.Item
              name="text"
              label="Example message"
              rules={[{ required: true, message: 'Enter an example' }]}
            >
              <Input.TextArea rows={2} />
            </Form.Item>
            <Space wrap>
              <Form.Item name="expectedKind" label="Expected kind">
                <Select
                  allowClear
                  style={{ width: 170 }}
                  options={[
                    'grooming',
                    'blackmail',
                    'romance_scam',
                    'self_harm',
                    'suspicious_url',
                    'bullying',
                  ].map((v) => ({ value: v, label: v }))}
                />
              </Form.Item>
              <Form.Item name="expectedBand" label="Expected level">
                <Select
                  style={{ width: 140 }}
                  options={['low', 'moderate', 'high', 'critical'].map((v) => ({
                    value: v,
                    label: v,
                  }))}
                />
              </Form.Item>
              <Form.Item label=" ">
                <Button htmlType="submit">Add test</Button>
              </Form.Item>
            </Space>
          </Form>
        )}
        {tests.isPending ? (
          <LoadingState />
        ) : tests.isError ? (
          <ErrorState onRetry={() => void tests.refetch()} />
        ) : tests.data.items.length === 0 ? (
          <EmptyState
            icon="inbox"
            title="No test cases"
            text="Add examples with the level you expect, then run them after changing thresholds."
          />
        ) : (
          <Table<TestRow>
            className="sr-table"
            rowKey="id"
            pagination={{ pageSize: 10 }}
            dataSource={tests.data.items}
            columns={[
              { title: 'Example', dataIndex: 'text', key: 't', ellipsis: true },
              {
                title: 'Expected',
                key: 'e',
                render: (_: unknown, r: TestRow) =>
                  `${r.expectedKind ?? 'any'} · ${r.expectedBand}`,
              },
              {
                title: 'Last run',
                key: 'l',
                render: (_: unknown, r: TestRow) => {
                  const x = result?.results.find((y) => y.id === r.id);
                  return x ? (
                    <Tag color={x.passed ? 'green' : 'red'}>
                      {x.passed ? 'Passed' : (x.problem ?? 'Failed')}
                    </Tag>
                  ) : (
                    '—'
                  );
                },
              },
              ...(isSuper
                ? [
                    {
                      title: '',
                      key: 'x',
                      render: (_: unknown, r: TestRow) => (
                        <Button
                          size="small"
                          onClick={() =>
                            void run(
                              () => api(`/admin/phase5/ai/tests/${r.id}`, { method: 'DELETE' }),
                              ['p5-ai-tests'],
                            )
                          }
                        >
                          Remove
                        </Button>
                      ),
                    },
                  ]
                : []),
            ]}
          />
        )}
      </SectionCard>
    </>
  );
}

function Services() {
  const q = useSummary();
  if (q.isPending) return <LoadingState />;
  if (q.isError) return <ErrorState onRetry={() => void q.refetch()} />;
  return (
    <SectionCard title="Outside services">
      <Table
        className="sr-table"
        rowKey="key"
        pagination={false}
        dataSource={q.data.integrations}
        columns={[
          { title: 'Service', dataIndex: 'label', key: 'l' },
          {
            title: 'Status',
            dataIndex: 'configured',
            key: 's',
            render: (v: boolean) => (
              <Tag color={v ? 'green' : 'default'}>{v ? 'Set up' : 'Not set up'}</Tag>
            ),
          },
          { title: 'Needs', dataIndex: 'needs', key: 'n' },
        ]}
      />
    </SectionCard>
  );
}
