{ API routes. They all get the /api prefix. }
unit Api;

{$mode delphi}{$H+}

interface

procedure ApiRoutes;

implementation

uses
  Clermont.Routing, Clermont.Auth, LoginController, PostController, CommentController, Post, SearchPostRequest, StoreCommentRequest;

{ these need a token. AuthorizeResource checks app/Policies/PostPolicy.pas }
procedure AuthenticatedRoutes;
var
  Comments: TCommentController;
begin
  Comments := Route.Controller<TCommentController>;
  Route.ApiResource('posts', TPostController).Excluding(['show']).AuthorizeResource(TPost);
  Route.Post<TStoreCommentRequest, TPost>('/posts/{post}/comments', Comments.Store).Name('posts.comments.store');
end;

procedure ApiRoutes;
var
  Account: TLoginController;
  Posts: TPostController;
begin
  Account := Route.Controller<TLoginController>;
  Posts := Route.Controller<TPostController>;

  Route.Post<TLoginRequest>('/login', Account.Login).Middleware('throttle:30,1,login').Name('login');
  Route.Get<TSearchPostRequest>('/posts', Posts.Search).Name('posts.index');
  Route.Get<TPost>('/posts/{post}', Posts.Show).Name('posts.show');

  Route.Middleware(['auth:tokens']).Group(AuthenticatedRoutes);
end;

end.
