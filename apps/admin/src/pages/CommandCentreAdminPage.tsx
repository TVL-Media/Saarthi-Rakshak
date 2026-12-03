import { zodResolver } from '@hookform/resolvers/zod';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Alert, Button, Input, Modal, Select, Table, Tag } from 'antd';
import { useState } from 'react';
import { Controller, useForm } from 'react-hook-form';
import { z } from 'zod';
import { api, ApiError, post } from '../api';
import { EmptyState, ErrorState, LoadingState, SectionCard } from '../components/states';
import { formatTime } from '../format';

type OperatorRole = 'operator' | 'supervisor' | 'auditor';

interface Operator {
  id: string;
  loginId: string;
  name: string;
  role: OperatorRole;
  region: string;
  disabled: boolean;
  locked: boolean;
  lastLoginAt: string | null;
  mustChangePassword: boolean;
}

interface ActivityRow {
  id: string;
  action: string;
  login_id: string | null;
  operator: string | null;
  target_id: string | null;
  reason: string | null;
  created_at: string;
}

const ROLE_LABEL: Record<OperatorRole, string> = {
  operator: 'Operator',
  supervisor: 'Supervisor',
  auditor: 'Auditor',
};
const ROLE_HINT: Record<OperatorRole, string> = {
  operator: 'Takes cases, adds notes, closes cases, runs shifts.',
  supervisor: 'Everything an operator can, plus taking over cases, reports and the activity log.',
  auditor: 'Looks only. Cannot act on any case. Can read reports and the activity log.',
};

const KEY = ['cc-operators'] as const;
const ACTIVITY_KEY = ['cc-activity'] as const;

/** Shown once, never kept in the browser. */
interface Issued {
  loginId: string;
  temporaryPassword: string;
}

const ACTION_TEXT: Record<string, string> = {
  'cc_auth.login_succeeded': 'Signed in',
  'cc_auth.login_failed': 'Failed sign-in',
  'cc_auth.locked': 'Account locked after wrong passwords',
  'cc_auth.login_refused': 'Sign-in refused',
  'cc_auth.logout': 'Signed out',
  'cc_auth.password_changed': 'Changed password',
  'cc_auth.access_denied': 'Refused (role)',
  'cc.queue_viewed': 'Opened the queue',
  'cc.map_viewed': 'Opened the map',
  'cc.case_viewed': 'Opened a case',
  'cc.case_claimed': 'Took a case',
  'cc.case_released': 'Released a case',
  'cc.case_note_added': 'Added a note',
  'cc.case_closed': 'Closed a case',
  'cc.case_reopened': 'Reopened a case',
  'cc.shift_started': 'Started a shift',
  'cc.shift_ended': 'Ended a shift',
  'cc.handover_acknowledged': 'Acknowledged a handover',
  'cc.report_viewed': 'Opened reports',
  'cc.audit_viewed': 'Opened the activity log',
};

export function CommandCentreAdminBody() {
  const queryClient = useQueryClient();
  const operators = useQuery({
    queryKey: KEY,
    queryFn: () => api<Operator[]>('/admin/command-centre/operators'),
  });
  const activity = useQuery({
    queryKey: ACTIVITY_KEY,
    queryFn: () => api<ActivityRow[]>('/admin/command-centre/activity'),
  });
  const [adding, setAdding] = useState(false);
  const [issued, setIssued] = useState<Issued | null>(null);
  const [confirming, setConfirming] = useState<{ op: Operator; what: 'reset' | 'disable' } | null>(
    null,
  );

  const refresh = () => {
    void queryClient.invalidateQueries({ queryKey: KEY });
    void queryClient.invalidateQueries({ queryKey: ACTIVITY_KEY });
  };
  const enable = useMutation({
    mutationFn: (id: string) => post(`/admin/command-centre/operators/${id}/enable`),
    onSuccess: refresh,
  });

  if (operators.isPending) return <LoadingState />;
  if (operators.isError) return <ErrorState onRetry={() => void operators.refetch()} />;

  const columns = [
    {
      title: 'Name',
      key: 'name',
      render: (_: unknown, o: Operator) => (
        <span>
          {o.name} {o.disabled && <Tag className="sr-tag">Disabled</Tag>}
          {o.locked && <Tag className="sr-tag">Locked</Tag>}
          {o.mustChangePassword && !o.disabled && <Tag className="sr-tag">New</Tag>}
        </span>
      ),
    },
    {
      title: 'Login ID',
      key: 'loginId',
      render: (_: unknown, o: Operator) => <span className="sr-mono">{o.loginId}</span>,
    },
    {
      title: 'Role',
      key: 'role',
      render: (_: unknown, o: Operator) => (
        <Tag className="sr-tag sr-tag-role">{ROLE_LABEL[o.role]}</Tag>
      ),
    },
    { title: 'Region', dataIndex: 'region', key: 'region' },
    {
      title: 'Last sign-in',
      key: 'last',
      render: (_: unknown, o: Operator) => (
        <span className="sr-mono">{formatTime(o.lastLoginAt)}</span>
      ),
    },
    {
      title: '',
      key: 'actions',
      render: (_: unknown, o: Operator) => (
        <span className="sr-row-actions">
          {!o.disabled && (
            <Button
              type="link"
              className="sr-link-left"
              onClick={() => setConfirming({ op: o, what: 'reset' })}
            >
              Reset password
            </Button>
          )}
          {o.disabled ? (
            <Button type="link" className="sr-link-left" onClick={() => enable.mutate(o.id)}>
              Enable
            </Button>
          ) : (
            <Button
              type="link"
              className="sr-link-left"
              onClick={() => setConfirming({ op: o, what: 'disable' })}
            >
              Disable
            </Button>
          )}
        </span>
      ),
    },
  ];

  return (
    <>
      <Alert
        type="info"
        showIcon
        title="The Command Centre is a separate website for staff."
        description="Operators sign in there with the login ID and password you create here. They cannot open this admin panel. Turn the website on in Settings (Command Centre website) when staff are ready. Sarthi Rakshak alerts guardians and helps people call 112; it is not a 24/7 monitoring service unless the client's staffing is live and the wording is approved."
        style={{ marginBottom: 16 }}
      />
      <SectionCard>
        <div className="sr-card-head">
          <h2 className="sr-card-title">Operators</h2>
          <Button type="primary" onClick={() => setAdding(true)}>
            Add operator
          </Button>
        </div>
        {operators.data.length === 0 ? (
          <EmptyState
            icon="user"
            title="No operators yet"
            text="Add the first operator. You will get a login ID and a one-time password to give them."
          />
        ) : (
          <Table
            className="sr-table"
            rowKey="id"
            columns={columns}
            dataSource={operators.data}
            pagination={false}
            scroll={{ x: 'max-content' }}
            rowClassName={(o) => (o.disabled ? 'sr-row-removed' : '')}
          />
        )}
      </SectionCard>

      <SectionCard title="What operators did (latest 200)">
        {activity.isPending ? (
          <LoadingState />
        ) : activity.isError ? (
          <ErrorState onRetry={() => void activity.refetch()} />
        ) : activity.data.length === 0 ? (
          <EmptyState
            icon="list"
            title="No activity yet"
            text="Every sign-in, case view and action by an operator will appear here."
          />
        ) : (
          <Table
            className="sr-table"
            rowKey="id"
            size="small"
            dataSource={activity.data}
            pagination={{ pageSize: 10, hideOnSinglePage: true }}
            columns={[
              {
                title: 'When',
                key: 'at',
                render: (_: unknown, r: ActivityRow) => (
                  <span className="sr-mono">{formatTime(r.created_at)}</span>
                ),
              },
              {
                title: 'Operator',
                key: 'op',
                render: (_: unknown, r: ActivityRow) => r.operator ?? r.login_id ?? 'Unknown',
              },
              {
                title: 'What',
                key: 'what',
                render: (_: unknown, r: ActivityRow) =>
                  (ACTION_TEXT[r.action] ?? r.action) + (r.reason ? ` (${r.reason})` : ''),
              },
              {
                title: 'Case',
                key: 'case',
                render: (_: unknown, r: ActivityRow) =>
                  r.target_id ? <span className="sr-mono">{r.target_id.slice(0, 8)}</span> : '',
              },
            ]}
          />
        )}
      </SectionCard>

      {adding && (
        <AddOperatorModal
          onClose={() => setAdding(false)}
          onAdded={(result) => {
            setAdding(false);
            setIssued(result);
            refresh();
          }}
        />
      )}
      {confirming && (
        <ConfirmModal
          op={confirming.op}
          what={confirming.what}
          onClose={() => setConfirming(null)}
          onDone={(result) => {
            setConfirming(null);
            if (result) setIssued(result);
            refresh();
          }}
        />
      )}
      {issued && <PasswordModal issued={issued} onClose={() => setIssued(null)} />}
    </>
  );
}

const addSchema = z.object({
  name: z.string().trim().min(2, 'Enter a name'),
  loginId: z
    .string()
    .trim()
    .toLowerCase()
    .regex(
      /^[a-z0-9][a-z0-9._-]{3,31}$/,
      'Login ID: 4 to 32 letters, numbers, dot, dash or underscore',
    ),
  role: z.enum(['operator', 'supervisor', 'auditor']),
});
type AddForm = z.infer<typeof addSchema>;

function AddOperatorModal(props: { onClose: () => void; onAdded: (issued: Issued) => void }) {
  const { control, handleSubmit, formState, watch } = useForm<AddForm>({
    resolver: zodResolver(addSchema),
    defaultValues: { name: '', loginId: '', role: 'operator' },
  });
  const add = useMutation({
    mutationFn: (form: AddForm) =>
      post<{ loginId: string; temporaryPassword: string }>('/admin/command-centre/operators', form),
    onSuccess: (result) =>
      props.onAdded({ loginId: result.loginId, temporaryPassword: result.temporaryPassword }),
  });
  const error =
    add.error instanceof ApiError
      ? add.error.serverMessage
      : add.error
        ? "Couldn't add the operator. Check your internet connection and try again."
        : undefined;
  const submit = handleSubmit((form) => add.mutate(form));

  return (
    <Modal
      open
      title="Add operator"
      onCancel={props.onClose}
      okText="Add operator"
      onOk={() => void submit()}
      confirmLoading={add.isPending}
    >
      <form className="sr-modal-body" onSubmit={(e) => void submit(e)} noValidate>
        {error && <Alert type="error" title={error} />}
        <div className="sr-field">
          <label htmlFor="o-name">Full name</label>
          <Controller
            name="name"
            control={control}
            render={({ field }) => (
              <Input {...field} id="o-name" status={formState.errors.name ? 'error' : undefined} />
            )}
          />
          {formState.errors.name && (
            <span className="sr-err-text">{formState.errors.name.message}</span>
          )}
        </div>
        <div className="sr-field">
          <label htmlFor="o-login">Login ID</label>
          <Controller
            name="loginId"
            control={control}
            render={({ field }) => (
              <Input
                {...field}
                id="o-login"
                autoComplete="off"
                placeholder="for example noida.op1"
                status={formState.errors.loginId ? 'error' : undefined}
              />
            )}
          />
          {formState.errors.loginId && (
            <span className="sr-err-text">{formState.errors.loginId.message}</span>
          )}
        </div>
        <div className="sr-field">
          <label htmlFor="o-role">Role</label>
          <Controller
            name="role"
            control={control}
            render={({ field }) => (
              <Select
                id="o-role"
                value={field.value}
                onChange={field.onChange}
                options={(Object.keys(ROLE_LABEL) as OperatorRole[]).map((r) => ({
                  value: r,
                  label: ROLE_LABEL[r],
                }))}
              />
            )}
          />
          <small className="sr-hint">{ROLE_HINT[watch('role')]}</small>
        </div>
      </form>
    </Modal>
  );
}

function ConfirmModal(props: {
  op: Operator;
  what: 'reset' | 'disable';
  onClose: () => void;
  onDone: (issued: Issued | null) => void;
}) {
  const reset = props.what === 'reset';
  const run = useMutation({
    mutationFn: () =>
      post<{ temporaryPassword: string } | undefined>(
        `/admin/command-centre/operators/${props.op.id}/${reset ? 'reset-password' : 'disable'}`,
      ),
    onSuccess: (result) =>
      props.onDone(
        reset && result
          ? { loginId: props.op.loginId, temporaryPassword: result.temporaryPassword }
          : null,
      ),
  });
  return (
    <Modal
      open
      title={reset ? `Reset password for ${props.op.name}?` : `Disable ${props.op.name}?`}
      onCancel={props.onClose}
      okText={reset ? 'Reset password' : 'Disable'}
      okButtonProps={{ danger: !reset }}
      onOk={() => run.mutate()}
      confirmLoading={run.isPending}
    >
      <p>
        {reset
          ? 'A new one-time password is made, and every open sign-in of this operator ends at once.'
          : 'This operator is signed out at once and cannot sign in again until you enable them.'}
      </p>
      {run.isError && <Alert type="error" title="That did not work. Try again." />}
    </Modal>
  );
}

function PasswordModal(props: { issued: Issued; onClose: () => void }) {
  const [copied, setCopied] = useState(false);
  return (
    <Modal
      open
      title="Give these sign-in details to the operator"
      onCancel={props.onClose}
      footer={[
        <Button key="done" type="primary" onClick={props.onClose}>
          Done
        </Button>,
      ]}
    >
      <div className="sr-modal-body">
        <div>
          <strong>Login ID</strong>
          <div className="sr-key" data-testid="cc-login-id">
            {props.issued.loginId}
          </div>
        </div>
        <div>
          <strong>Temporary password</strong>
          <div className="sr-key sr-password" data-testid="temporary-password">
            {props.issued.temporaryPassword}
          </div>
        </div>
        <div>
          <Button
            onClick={() => {
              void navigator.clipboard.writeText(
                `Login ID: ${props.issued.loginId}\nTemporary password: ${props.issued.temporaryPassword}`,
              );
              setCopied(true);
            }}
          >
            {copied ? 'Copied' : 'Copy both'}
          </Button>
        </div>
        <p className="sr-muted">
          Give these to the person directly (in person or on a phone call). Don't send them by email
          or WhatsApp.
        </p>
        <p className="sr-hint">
          The password is shown only now, works for 24 hours, and must be changed at the first
          sign-in.
        </p>
      </div>
    </Modal>
  );
}
