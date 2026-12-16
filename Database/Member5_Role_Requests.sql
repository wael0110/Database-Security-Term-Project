/* Member 5 - Part B: Role Upgrade Request Workflow
   Run in SRMS as a database administrator after Member 1 and Member 2 scripts.
   Uses existing USERS(UserID, Username, Role, ClearanceLevel, IsActive).
*/
IF OBJECT_ID('dbo.ROLE_REQUESTS','U') IS NULL
BEGIN
    CREATE TABLE dbo.ROLE_REQUESTS(
        RequestID INT IDENTITY(1,1) PRIMARY KEY,
        UserID INT NOT NULL,
        CurrentRole NVARCHAR(20) NOT NULL,
        RequestedRole NVARCHAR(20) NOT NULL,
        Reason NVARCHAR(1000) NOT NULL,
        RequestDate DATETIME2(0) NOT NULL CONSTRAINT DF_ROLE_REQUESTS_Date DEFAULT SYSDATETIME(),
        Status NVARCHAR(10) NOT NULL CONSTRAINT DF_ROLE_REQUESTS_Status DEFAULT 'Pending',
        ReviewedBy SYSNAME NULL,
        ReviewedDate DATETIME2(0) NULL,
        CONSTRAINT FK_ROLE_REQUESTS_USERS FOREIGN KEY(UserID) REFERENCES dbo.USERS(UserID),
        CONSTRAINT CK_ROLE_REQUESTS_Status CHECK(Status IN ('Pending','Approved','Denied')),
        CONSTRAINT CK_ROLE_REQUESTS_Role CHECK(RequestedRole IN ('Instructor','TA','Student','Guest'))
    );
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_sec_SubmitRoleRequest
    @RequestedRole NVARCHAR(20), @Reason NVARCHAR(1000)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @uid INT, @current NVARCHAR(20);
    SELECT @uid=UserID,@current=Role FROM dbo.USERS WHERE Username=USER_NAME() AND IsActive=1;
    IF @uid IS NULL THROW 50101,'Active user account not found.',1;
    IF @current='Admin' THROW 50102,'Admin cannot submit a role-upgrade request.',1;
    IF @RequestedRole NOT IN ('Instructor','TA','Student','Guest') THROW 50103,'Invalid requested role.',1;
    IF @RequestedRole=@current THROW 50104,'Requested role must differ from current role.',1;
    IF NULLIF(LTRIM(RTRIM(@Reason)),'') IS NULL THROW 50105,'A reason is required.',1;
    IF EXISTS(SELECT 1 FROM dbo.ROLE_REQUESTS WHERE UserID=@uid AND Status='Pending')
        THROW 50106,'You already have a pending request.',1;
    INSERT dbo.ROLE_REQUESTS(UserID,CurrentRole,RequestedRole,Reason)
    VALUES(@uid,@current,@RequestedRole,@Reason);
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_sec_GetPendingRoleRequests
AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'),0)=0 THROW 50107,'Admin access required.',1;
    SELECT r.RequestID,u.Username,r.CurrentRole,r.RequestedRole,r.Reason,r.RequestDate,r.Status
    FROM dbo.ROLE_REQUESTS r JOIN dbo.USERS u ON u.UserID=r.UserID
    WHERE r.Status='Pending' ORDER BY r.RequestDate;
END;
GO
CREATE OR ALTER PROCEDURE dbo.usp_sec_ReviewRoleRequest
    @RequestID INT, @Approve BIT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'),0)=0 THROW 50107,'Admin access required.',1;
    BEGIN TRAN;
    DECLARE @uid INT,@role NVARCHAR(20),@status NVARCHAR(10);
    SELECT @uid=UserID,@role=RequestedRole,@status=Status FROM dbo.ROLE_REQUESTS WITH(UPDLOCK,HOLDLOCK) WHERE RequestID=@RequestID;
    IF @uid IS NULL OR @status<>'Pending' THROW 50108,'Request not found or already reviewed.',1;
    IF @Approve=1
    BEGIN
        UPDATE dbo.USERS SET Role=@role,
            ClearanceLevel=CASE @role WHEN 'Instructor' THEN 2 WHEN 'TA' THEN 2 WHEN 'Student' THEN 1 ELSE 0 END
        WHERE UserID=@uid AND Role<>'Admin';
        IF @@ROWCOUNT<>1 THROW 50109,'Could not update user role.',1;
    END;
    UPDATE dbo.ROLE_REQUESTS SET Status=CASE WHEN @Approve=1 THEN 'Approved' ELSE 'Denied' END,
        ReviewedBy=USER_NAME(),ReviewedDate=SYSDATETIME() WHERE RequestID=@RequestID;
    COMMIT;
END;
GO



USE SRMS;
GO

CREATE OR ALTER PROCEDURE dbo.usp_sec_ReviewRoleRequest
    @RequestID INT,
    @Approve BIT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50107, 'Admin access required.', 1;

    DECLARE
        @uid INT,
        @username SYSNAME,
        @oldRole NVARCHAR(20),
        @newRole NVARCHAR(20),
        @status NVARCHAR(10),
        @sql NVARCHAR(MAX);

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT
            @uid = r.UserID,
            @status = r.Status,
            @newRole = r.RequestedRole,
            @username = u.Username,
            @oldRole = u.Role
        FROM dbo.ROLE_REQUESTS r WITH (UPDLOCK, HOLDLOCK)
        JOIN dbo.USERS u ON u.UserID = r.UserID
        WHERE r.RequestID = @RequestID;

        IF @uid IS NULL OR @status <> 'Pending'
            THROW 50108, 'Request not found or already reviewed.', 1;

        IF @Approve = 1
        BEGIN
            IF @newRole NOT IN ('Instructor','TA','Student','Guest')
                THROW 50110, 'Invalid requested role.', 1;

            IF @oldRole = 'Admin'
                THROW 50111, 'Cannot change Admin role.', 1;

            SET @sql =
                N'ALTER ROLE ' + QUOTENAME(N'SRMS_' + @oldRole) +
                N' DROP MEMBER ' + QUOTENAME(@username) +
                N'; ALTER ROLE ' + QUOTENAME(N'SRMS_' + @newRole) +
                N' ADD MEMBER ' + QUOTENAME(@username) + N';';

            UPDATE dbo.USERS
            SET Role = @newRole,
                ClearanceLevel =
                    CASE @newRole
                        WHEN 'Instructor' THEN 2
                        WHEN 'TA' THEN 2
                        WHEN 'Student' THEN 1
                        WHEN 'Guest' THEN 0
                    END
            WHERE UserID = @uid;

            EXEC sys.sp_executesql @sql;
        END;

        UPDATE dbo.ROLE_REQUESTS
        SET Status = CASE
                WHEN @Approve = 1 THEN 'Approved'
                ELSE 'Denied'
            END,
            ReviewedBy = USER_NAME(),
            ReviewedDate = SYSDATETIME()
        WHERE RequestID = @RequestID;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO

